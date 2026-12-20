import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import QuartzCore
import ScreenCaptureKit

struct CaptureConfiguration {
    let displayID: CGDirectDisplayID
    let excludingWindowNumbers: Set<Int>
    let exceptionWindowNumbers: Set<Int>
    /// Test-isolation only: named running applications (case-insensitive
    /// display name or bundle id) are excluded from video and audio capture.
    let excludingApplicationNames: Set<String>
    let outputWidth: Int
    let outputHeight: Int
    let framesPerSecond: Int
    let capturesAudio: Bool
    let sampleRate: Int
    let channelCount: Int
    let queueDepth: Int

    init(
        displayID: CGDirectDisplayID,
        excludingWindowNumbers: Set<Int>,
        exceptionWindowNumbers: Set<Int> = [],
        excludingApplicationNames: Set<String> = [],
        outputWidth: Int,
        outputHeight: Int,
        framesPerSecond: Int = 30,
        capturesAudio: Bool = false,
        sampleRate: Int = 48_000,
        channelCount: Int = 2,
        queueDepth: Int = 3
    ) {
        self.displayID = displayID
        self.excludingWindowNumbers = excludingWindowNumbers
        self.exceptionWindowNumbers = exceptionWindowNumbers
        self.excludingApplicationNames = Set(excludingApplicationNames.map { $0.lowercased() })
        self.outputWidth = outputWidth
        self.outputHeight = outputHeight
        self.framesPerSecond = framesPerSecond
        self.capturesAudio = capturesAudio
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.queueDepth = queueDepth
    }
}

struct CaptureExclusionInspection: Codable {
    let requestedWindowNumbers: [Int]
    let ownProcessWindowsSeenInShareableContent: [Int]
    let matchingWindowsFound: Int
    let strategy: String
    let excludedApplicationsRequested: [String]
    let excludedApplicationsMatched: [String]
    let shareableContentFetchAttempts: Int
    let ownApplicationFoundInShareableContent: Bool
    let includedApplicationsContainOwnApplication: Bool?
    let includedWindowCount: Int?
    let includedWindowsContainExcludedOverlay: Bool?
    let excludedWindowMatchedOverlayNumber: Bool
    let cgWindowListShowsOverlayOnScreen: Bool
    let cgWindowSharingState: Int?
}

struct CaptureStartSummary: Codable {
    let displayID: UInt32
    let scDisplayReportedWidth: Int
    let scDisplayReportedHeight: Int
    let scDisplayFrame: [Double]
    let outputWidth: Int
    let outputHeight: Int
    let minimumFrameIntervalSeconds: Double
    let framesPerSecond: Int
    let pixelFormat: String
    let pixelFormatFourCC: UInt32
    let showsCursor: Bool
    let capturesAudio: Bool
    let excludesCurrentProcessAudio: Bool
    let queueDepth: Int
    let captureResolution: String
    let colorSpaceName: String
    let exclusion: CaptureExclusionInspection
    let screenCapturePreflight: Bool
    let startLatencySeconds: Double
}

struct CaptureStatusCounts: Codable {
    let complete: Int
    let idle: Int
    let blank: Int
    let suspended: Int
    let started: Int
    let stopped: Int
    let missingAttachment: Int
    let missingImageBuffer: Int
}

struct AudioCaptureInspection: Codable {
    let requested: Bool
    let callbacks: Int
    let decodedBuffers: Int
    let decodeFailures: Int
    let samplesDelivered: Int
    let firstCallbackLatencySeconds: Double?
    let sampleRate: Double?
    let channels: Int?
    let bitsPerChannel: Int?
    let formatFlags: UInt32?
    let nonInterleaved: Bool?
    let lastError: String?
}

struct CaptureInspection: Codable {
    let started: Bool
    let startError: String?
    let unexpectedStopError: String?
    let configuration: CaptureStartSummary?
    let statusCounts: CaptureStatusCounts
    let videoCallbacks: Int
    let firstFrameWallLatencySeconds: Double?
    let activeCaptureSeconds: Double
    let measuredFPS: Double
    let lastFrameWidth: Int?
    let lastFrameHeight: Int?
    let lastFramePixelFormatFourCC: UInt32?
    let handoff: CaptureHandoffSnapshot
    let textureBridgeCreations: Int
    let textureBridgeFailures: Int
    let textureBridgeLastError: String?
    let textureBridgeLastSize: [Int]?
    let stoppedCleanly: Bool
    let stopTimedOut: Bool
    let stopError: String?
    let audio: AudioCaptureInspection?
}

struct CaptureStopOutcome {
    let cleanly: Bool
    let timedOut: Bool
    let error: String?
}

private struct CaptureMutableMetrics {
    var complete = 0
    var idle = 0
    var blank = 0
    var suspended = 0
    var started = 0
    var stopped = 0
    var missingAttachment = 0
    var missingImageBuffer = 0
    var videoCallbacks = 0
    var firstFrameWallTime: CFTimeInterval?
    var startWallTime: CFTimeInterval?
    var lastFrameWallTime: CFTimeInterval?
    var lastFrameWidth: Int?
    var lastFrameHeight: Int?
    var lastFramePixelFormat: OSType?
    var unexpectedStopError: String?
    var audioStartWallTime: CFTimeInterval?
    var audioFirstCallbackWallTime: CFTimeInterval?
    var audioCallbacks = 0
    var audioDecodedBuffers = 0
    var audioDecodeFailures = 0
    var audioSamplesDelivered = 0
    var audioSampleRate: Double?
    var audioChannels: Int?
    var audioBitsPerChannel: Int?
    var audioFormatFlags: UInt32?
    var audioNonInterleaved: Bool?
    var audioLastError: String?
}

/// Owns one SCStream. Video arrives on a dedicated serial queue; audio (from
/// POC-05 onward) arrives on a second queue so FFT work cannot stall video.
final class ScreenCaptureController: NSObject, SCStreamOutput, SCStreamDelegate {
    let configuration: CaptureConfiguration
    var onVideoFrame: ((CVPixelBuffer, CMTime, CFTimeInterval?, [CGRect]) -> Void)?
    var onAudioSamples: (([Float], Double) -> Void)?
    var onUnexpectedStop: ((String) -> Void)?

    private let log = PulseLog.shared
    private let videoQueue = DispatchQueue(label: "com.pulseedge.capture.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "com.pulseedge.capture.audio", qos: .userInteractive)
    private let stateLock = NSLock()
    private var stream: SCStream?
    private var metrics = CaptureMutableMetrics()
    private var isStopping = false
    private var didStop = false
    private var dirtyRectDebugLogs = 0

    init(configuration: CaptureConfiguration) {
        self.configuration = configuration
        super.init()
    }

    private func withStateLock<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }

    func start(completion: @escaping (Result<CaptureStartSummary, Error>) -> Void) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let summary = try await self.performStart()
                DispatchQueue.main.async { completion(.success(summary)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func performStart() async throws -> CaptureStartSummary {
        let startTime = CACurrentMediaTime()
        let preflight = CGPreflightScreenCaptureAccess()
        log.info("Screen capture preflight=\(preflight); requesting SCShareableContent...")

        // SCShareableContent's window inventory can lag a just-created overlay
        // by a few hundred milliseconds. Retry until its window ID appears so
        // that the overlay can be explicitly excluded (rather than relying on
        // the display filter's snapshot having caught up).
        var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var fetchAttempts = 1
        var excludedWindows = content.windows.filter {
            configuration.excludingWindowNumbers.contains(Int($0.windowID))
        }
        while excludedWindows.isEmpty && fetchAttempts < 7 {
            try? await Task.sleep(nanoseconds: 180_000_000)
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            fetchAttempts += 1
            excludedWindows = content.windows.filter {
                configuration.excludingWindowNumbers.contains(Int($0.windowID))
            }
        }
        guard let display = content.displays.first(where: { $0.displayID == configuration.displayID }) else {
            throw CaptureSetupError.displayUnavailable(configuration.displayID, content.displays.map(\.displayID))
        }

        let ownProcessWindows = content.windows.filter {
            $0.owningApplication?.processID == getpid()
        }
        let ownApplication = content.applications.first {
            $0.processID == getpid()
        }
        let matchedOverlay = excludedWindows.contains {
            configuration.excludingWindowNumbers.contains(Int($0.windowID))
        }
        let excludedNumbers = excludedWindows.map { Int($0.windowID) }.sorted()
        let exceptionWindows = content.windows.filter {
            configuration.exceptionWindowNumbers.contains(Int($0.windowID))
        }
        let matchedExcludedApplications = content.applications.filter { application in
            let name = application.applicationName.lowercased()
            let bundle = (application.bundleIdentifier ?? "").lowercased()
            return configuration.excludingApplicationNames.contains(name)
                || configuration.excludingApplicationNames.contains(bundle)
        }
        log.info("SCShareableContent attempts=\(fetchAttempts): displays=\(content.displays.count) windows=\(content.windows.count) ownProcessWindows=\(ownProcessWindows.map { Int($0.windowID) }) matchedExclusions=\(excludedNumbers) ownApp=\(ownApplication?.applicationName ?? "nil") exceptionWindows=\(exceptionWindows.map { Int($0.windowID) })")

        let filter: SCContentFilter
        let exclusionStrategy: String
        if !configuration.excludingApplicationNames.isEmpty, let ownApplication {
            // Test isolation path: exclude PulseEdge (overlay) and named apps
            // from both video and audio, while explicitly excepting the demo
            // canvas window owned by PulseEdge.
            let appsToExclude = [ownApplication] + matchedExcludedApplications
            filter = SCContentFilter(
                display: display,
                excludingApplications: appsToExclude,
                exceptingWindows: exceptionWindows
            )
            exclusionStrategy = "excludingApplications"
            log.info("Application-isolation capture filter: excluding apps \(appsToExclude.map(\.applicationName)) excepting windows \(exceptionWindows.map { Int($0.windowID) })")
        } else if !excludedWindows.isEmpty {
            filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
            exclusionStrategy = "excludingWindows"
        } else if let ownApplication {
            // Fallback: exclude every window owned by PulseEdge, while allowing
            // explicitly excepted test windows (the controlled demo canvas).
            filter = SCContentFilter(
                display: display,
                excludingApplications: [ownApplication],
                exceptingWindows: exceptionWindows
            )
            exclusionStrategy = "excludingApplicationExceptingWindows"
            log.warn("Overlay window still absent from SCShareableContent after \(fetchAttempts) attempts; using application-level exclusion fallback")
        } else {
            filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
            exclusionStrategy = "none-fallback"
            log.warn("Overlay window and own SCRunningApplication are both absent from SCShareableContent; cannot verify exclusion via filter")
        }

        var includedWindowCount: Int?
        var includedContainsOverlay: Bool?
        var includedApplicationsContainOwnApp: Bool?
        if #available(macOS 15.2, *) {
            let included = filter.includedWindows
            includedWindowCount = included.count
            includedContainsOverlay = included.contains {
                configuration.excludingWindowNumbers.contains(Int($0.windowID))
            }
            if let ownApplication {
                includedApplicationsContainOwnApp = filter.includedApplications.contains {
                    $0.processID == ownApplication.processID
                }
            }
        }

        let overlayCGInfo = Self.cgWindowInfo(windowNumber: configuration.excludingWindowNumbers.first)

        let streamConfiguration = SCStreamConfiguration()
        streamConfiguration.width = configuration.outputWidth
        streamConfiguration.height = configuration.outputHeight
        streamConfiguration.minimumFrameInterval = CMTime(
            value: 1,
            timescale: CMTimeScale(max(configuration.framesPerSecond, 1))
        )
        streamConfiguration.queueDepth = configuration.queueDepth
        streamConfiguration.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfiguration.showsCursor = false
        if #available(macOS 15.0, *) {
            streamConfiguration.showMouseClicks = false
        }
        streamConfiguration.scalesToFit = false
        streamConfiguration.preservesAspectRatio = true
        streamConfiguration.captureResolution = .best
        streamConfiguration.shouldBeOpaque = true
        streamConfiguration.colorSpaceName = CGColorSpace.sRGB
        streamConfiguration.capturesAudio = configuration.capturesAudio
        streamConfiguration.excludesCurrentProcessAudio = true
        streamConfiguration.sampleRate = configuration.sampleRate
        streamConfiguration.channelCount = configuration.channelCount

        let stream = SCStream(filter: filter, configuration: streamConfiguration, delegate: self)
        _ = withStateLock {
            self.stream = stream
            self.isStopping = false
            self.didStop = false
        }

        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        if configuration.capturesAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }

        _ = withStateLock {
            metrics.startWallTime = CACurrentMediaTime()
            metrics.audioStartWallTime = metrics.startWallTime
        }
        try await stream.startCapture()
        let latency = CACurrentMediaTime() - startTime

        let exclusion = CaptureExclusionInspection(
            requestedWindowNumbers: configuration.excludingWindowNumbers.sorted(),
            ownProcessWindowsSeenInShareableContent: ownProcessWindows.map { Int($0.windowID) }.sorted(),
            matchingWindowsFound: excludedWindows.count,
            strategy: exclusionStrategy,
            excludedApplicationsRequested: configuration.excludingApplicationNames.sorted(),
            excludedApplicationsMatched: matchedExcludedApplications.map(\.applicationName).sorted(),
            shareableContentFetchAttempts: fetchAttempts,
            ownApplicationFoundInShareableContent: ownApplication != nil,
            includedApplicationsContainOwnApplication: includedApplicationsContainOwnApp,
            includedWindowCount: includedWindowCount,
            includedWindowsContainExcludedOverlay: includedContainsOverlay,
            excludedWindowMatchedOverlayNumber: matchedOverlay,
            cgWindowListShowsOverlayOnScreen: overlayCGInfo?["onscreen"] as? Bool ?? false,
            cgWindowSharingState: overlayCGInfo?["sharingState"] as? Int
        )
        let summary = CaptureStartSummary(
            displayID: display.displayID,
            scDisplayReportedWidth: display.width,
            scDisplayReportedHeight: display.height,
            scDisplayFrame: [display.frame.origin.x, display.frame.origin.y, display.frame.width, display.frame.height],
            outputWidth: configuration.outputWidth,
            outputHeight: configuration.outputHeight,
            minimumFrameIntervalSeconds: 1.0 / Double(max(configuration.framesPerSecond, 1)),
            framesPerSecond: configuration.framesPerSecond,
            pixelFormat: "BGRA8",
            pixelFormatFourCC: streamConfiguration.pixelFormat,
            showsCursor: streamConfiguration.showsCursor,
            capturesAudio: streamConfiguration.capturesAudio,
            excludesCurrentProcessAudio: streamConfiguration.excludesCurrentProcessAudio,
            queueDepth: streamConfiguration.queueDepth,
            captureResolution: "best",
            colorSpaceName: "sRGB",
            exclusion: exclusion,
            screenCapturePreflight: preflight,
            startLatencySeconds: latency
        )
        log.info("Screen capture started in \(String(format: "%.3f", latency))s: display=\(display.displayID) output=\(configuration.outputWidth)x\(configuration.outputHeight)@\(configuration.framesPerSecond) cursor=\(streamConfiguration.showsCursor) strategy=\(exclusionStrategy) exclusionMatched=\(excludedWindows.count) includedContainsOverlay=\(String(describing: includedContainsOverlay))")
        return summary
    }

    private static func cgWindowInfo(windowNumber: Int?) -> [String: Any]? {
        guard let windowNumber,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for entry in list {
            if let number = entry[kCGWindowNumber as String] as? Int, number == windowNumber {
                return [
                    "onscreen": (entry[kCGWindowIsOnscreen as String] as? Bool) ?? (entry[kCGWindowIsOnscreen as String] as? Int == 1),
                    "sharingState": entry[kCGWindowSharingState as String] as? Int ?? -1
                ]
            }
        }
        return nil
    }

    /// Stops the stream and waits for ScreenCaptureKit to acknowledge. Called on
    /// the main thread from applicationWillTerminate. Completion may arrive on
    /// an internal queue, hence the bounded semaphore rather than an actor hop.
    @discardableResult
    func stop(timeout: TimeInterval = 3.0) -> (cleanly: Bool, timedOut: Bool, error: String?) {
        let streamToStop: SCStream?
        stateLock.lock()
        if isStopping || didStop {
            streamToStop = nil
        } else {
            isStopping = true
            streamToStop = stream
        }
        stateLock.unlock()

        guard let streamToStop else {
            stateLock.lock()
            let alreadyStopped = didStop
            stateLock.unlock()
            return (alreadyStopped, false, nil)
        }

        let semaphore = DispatchSemaphore(value: 0)
        let resultLock = NSLock()
        var stopErrorText: String?
        streamToStop.stopCapture { error in
            if let error {
                resultLock.lock()
                stopErrorText = error.localizedDescription
                resultLock.unlock()
            }
            semaphore.signal()
        }
        let waitResult = semaphore.wait(timeout: .now() + timeout)
        let timedOut = waitResult == .timedOut
        resultLock.lock()
        let errorText = stopErrorText
        resultLock.unlock()

        if !timedOut {
            do {
                try streamToStop.removeStreamOutput(self, type: .screen)
                if configuration.capturesAudio {
                    try streamToStop.removeStreamOutput(self, type: .audio)
                }
            } catch {
                log.warn("removeStreamOutput after stop: \(error.localizedDescription)")
            }
        }

        stateLock.lock()
        didStop = !timedOut
        isStopping = false
        if !timedOut {
            stream = nil
        }
        stateLock.unlock()

        if timedOut {
            log.warn("ScreenCaptureKit stopCapture timed out after \(timeout)s")
        } else {
            log.info("Screen capture stopped cleanly\(errorText.map { " (error: \($0))" } ?? "")")
        }
        return (!timedOut && errorText == nil, timedOut, errorText)
    }

    func inspection(
        started: Bool,
        startError: String?,
        summary: CaptureStartSummary?,
        handoff: CaptureHandoffSnapshot,
        textureBridge: CaptureTextureBridgeInspection,
        stopResult: CaptureStopOutcome
    ) -> CaptureInspection {
        stateLock.lock()
        let current = metrics
        let unexpected = current.unexpectedStopError
        stateLock.unlock()

        let nominalInterval = 1.0 / Double(max(configuration.framesPerSecond, 1))
        let activeSeconds: Double
        if let first = current.firstFrameWallTime, let last = current.lastFrameWallTime, last >= first {
            activeSeconds = last - first + nominalInterval
        } else {
            activeSeconds = 0
        }
        let fps = activeSeconds > 0 ? Double(current.complete) / activeSeconds : 0

        let firstFrameLatency: Double?
        if let start = current.startWallTime, let first = current.firstFrameWallTime {
            firstFrameLatency = max(0, first - start)
        } else {
            firstFrameLatency = nil
        }

        return CaptureInspection(
            started: started,
            startError: startError,
            unexpectedStopError: unexpected,
            configuration: summary,
            statusCounts: CaptureStatusCounts(
                complete: current.complete,
                idle: current.idle,
                blank: current.blank,
                suspended: current.suspended,
                started: current.started,
                stopped: current.stopped,
                missingAttachment: current.missingAttachment,
                missingImageBuffer: current.missingImageBuffer
            ),
            videoCallbacks: current.videoCallbacks,
            firstFrameWallLatencySeconds: firstFrameLatency,
            activeCaptureSeconds: activeSeconds,
            measuredFPS: fps,
            lastFrameWidth: current.lastFrameWidth,
            lastFrameHeight: current.lastFrameHeight,
            lastFramePixelFormatFourCC: current.lastFramePixelFormat,
            handoff: handoff,
            textureBridgeCreations: textureBridge.textureCreations,
            textureBridgeFailures: textureBridge.textureFailures,
            textureBridgeLastError: textureBridge.lastError,
            textureBridgeLastSize: textureBridge.lastTextureWidth.flatMap { width in
                textureBridge.lastTextureHeight.map { [width, $0] }
            },
            stoppedCleanly: stopResult.cleanly,
            stopTimedOut: stopResult.timedOut,
            stopError: stopResult.error,
            audio: configuration.capturesAudio ? makeAudioInspection(from: current) : nil
        )
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        switch outputType {
        case .screen:
            handleScreenSample(sampleBuffer)
        case .audio:
            handleAudioSample(sampleBuffer)
        default:
            break
        }
    }

    private func handleScreenSample(_ sampleBuffer: CMSampleBuffer) {
        let attachments = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[String: Any]])?.first
        var status: SCFrameStatus?
        if let rawStatus = attachments?[SCStreamFrameInfo.status.rawValue] as? Int {
            status = SCFrameStatus(rawValue: rawStatus)
        }
        let displayTicks: UInt64?
        if let number = attachments?[SCStreamFrameInfo.displayTime.rawValue] as? NSNumber {
            displayTicks = number.uint64Value
        } else if let value = attachments?[SCStreamFrameInfo.displayTime.rawValue] as? UInt64 {
            displayTicks = value
        } else if let value = attachments?[SCStreamFrameInfo.displayTime.rawValue] as? Int, value > 0 {
            displayTicks = UInt64(value)
        } else {
            displayTicks = nil
        }
        let sourceDisplayTime: CFTimeInterval?
        if let displayTicks, displayTicks > 0 {
            sourceDisplayTime = Self.secondsFromMachTicks(displayTicks)
        } else {
            sourceDisplayTime = nil
        }

        stateLock.lock()
        metrics.videoCallbacks += 1
        switch status {
        case .some(.complete): metrics.complete += 1
        case .some(.idle): metrics.idle += 1
        case .some(.blank): metrics.blank += 1
        case .some(.suspended): metrics.suspended += 1
        case .some(.started): metrics.started += 1
        case .some(.stopped): metrics.stopped += 1
        case .none: metrics.missingAttachment += 1
        default: metrics.missingAttachment += 1
        }
        stateLock.unlock()

        // .started is the first complete image after stream start (macOS 14+);
        // treat it as valid new content just like .complete.
        guard status == .complete || status == .started else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            stateLock.lock()
            metrics.missingImageBuffer += 1
            stateLock.unlock()
            return
        }

        let now = CACurrentMediaTime()
        stateLock.lock()
        if metrics.firstFrameWallTime == nil {
            metrics.firstFrameWallTime = now
        }
        metrics.lastFrameWallTime = now
        metrics.lastFrameWidth = CVPixelBufferGetWidth(pixelBuffer)
        metrics.lastFrameHeight = CVPixelBufferGetHeight(pixelBuffer)
        metrics.lastFramePixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        stateLock.unlock()

        let dirtyRects = Self.parseDirtyRects(
            attachments?[SCStreamFrameInfo.dirtyRects.rawValue],
            outputWidth: CVPixelBufferGetWidth(pixelBuffer),
            outputHeight: CVPixelBufferGetHeight(pixelBuffer)
        )
        if dirtyRectDebugLogs < 4 {
            dirtyRectDebugLogs += 1
            log.info("DirtyRects sample \(dirtyRectDebugLogs): count=\(dirtyRects.count) rects=\(dirtyRects.prefix(4).map { NSStringFromRect($0) }) output=\(CVPixelBufferGetWidth(pixelBuffer))x\(CVPixelBufferGetHeight(pixelBuffer)) rawType=\(String(describing: type(of: attachments?[SCStreamFrameInfo.dirtyRects.rawValue])))")
        }
        onVideoFrame?(pixelBuffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer), sourceDisplayTime, dirtyRects)
    }

    private static func parseDirtyRects(_ raw: Any?, outputWidth: Int, outputHeight: Int) -> [CGRect] {
        guard let entries = raw as? [Any], outputWidth > 0, outputHeight > 0 else { return [] }
        let bounds = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        var result: [CGRect] = []
        for entry in entries {
            var rect = CGRect.zero
            if let value = entry as? NSValue {
                rect = value.rectValue
            } else if let dictionary = entry as? [String: Any] {
                let x = (dictionary["X"] as? NSNumber)?.doubleValue ?? 0
                let y = (dictionary["Y"] as? NSNumber)?.doubleValue ?? 0
                let width = (dictionary["Width"] as? NSNumber)?.doubleValue ?? 0
                let height = (dictionary["Height"] as? NSNumber)?.doubleValue ?? 0
                rect = CGRect(x: x, y: y, width: width, height: height)
            }
            let clipped = rect.standardized.intersection(bounds)
            if !clipped.isNull && clipped.width > 0.01 && clipped.height > 0.01 {
                result.append(clipped)
            }
        }
        return result
    }

    private static func secondsFromMachTicks(_ ticks: UInt64) -> CFTimeInterval {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        guard info.denom != 0 else { return 0 }
        return Double(ticks) * Double(info.numer) / Double(info.denom) / 1_000_000_000.0
    }

    private func handleAudioSample(_ sampleBuffer: CMSampleBuffer) {
        let now = CACurrentMediaTime()
        stateLock.lock()
        metrics.audioCallbacks += 1
        if metrics.audioFirstCallbackWallTime == nil {
            metrics.audioFirstCallbackWallTime = now
        }
        stateLock.unlock()

        switch AudioSampleDecoder.decode(sampleBuffer) {
        case .success(let decoded):
            stateLock.lock()
            metrics.audioDecodedBuffers += 1
            metrics.audioSamplesDelivered += decoded.samples.count
            metrics.audioSampleRate = decoded.sampleRate
            metrics.audioChannels = decoded.channels
            metrics.audioBitsPerChannel = decoded.bitsPerChannel
            metrics.audioFormatFlags = decoded.formatFlags
            metrics.audioNonInterleaved = decoded.nonInterleaved
            stateLock.unlock()
            onAudioSamples?(decoded.samples, decoded.sampleRate)

        case .failure(let error):
            stateLock.lock()
            metrics.audioDecodeFailures += 1
            let isFirstError = metrics.audioLastError == nil
            metrics.audioLastError = error.localizedDescription
            stateLock.unlock()
            if isFirstError {
                log.error("Audio sample decode failed: \(error.localizedDescription)")
            }
        }
    }

    private func makeAudioInspection(from metrics: CaptureMutableMetrics) -> AudioCaptureInspection {
        let firstLatency: Double?
        if let audioStart = metrics.audioStartWallTime, let first = metrics.audioFirstCallbackWallTime {
            firstLatency = max(0, first - audioStart)
        } else {
            firstLatency = nil
        }
        return AudioCaptureInspection(
            requested: configuration.capturesAudio,
            callbacks: metrics.audioCallbacks,
            decodedBuffers: metrics.audioDecodedBuffers,
            decodeFailures: metrics.audioDecodeFailures,
            samplesDelivered: metrics.audioSamplesDelivered,
            firstCallbackLatencySeconds: firstLatency,
            sampleRate: metrics.audioSampleRate,
            channels: metrics.audioChannels,
            bitsPerChannel: metrics.audioBitsPerChannel,
            formatFlags: metrics.audioFormatFlags,
            nonInterleaved: metrics.audioNonInterleaved,
            lastError: metrics.audioLastError
        )
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        stateLock.lock()
        let intentional = isStopping
        if !intentional {
            metrics.unexpectedStopError = error.localizedDescription
        }
        stateLock.unlock()
        guard !intentional else { return }
        log.error("ScreenCaptureKit stopped unexpectedly: \(error.localizedDescription)")
        DispatchQueue.main.async { [weak self] in
            self?.onUnexpectedStop?(error.localizedDescription)
        }
    }
}

enum CaptureSetupError: LocalizedError {
    case displayUnavailable(CGDirectDisplayID, [CGDirectDisplayID])

    var errorDescription: String? {
        switch self {
        case .displayUnavailable(let requested, let available):
            return "Display \(requested) is not available to ScreenCaptureKit (available: \(available))"
        }
    }
}
