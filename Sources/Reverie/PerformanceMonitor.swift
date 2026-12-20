import Darwin
import Foundation
import IOKit
import QuartzCore

struct PerformanceContext {
    let framesPresented: Int
    let activeRenderTicks: Int
    let captureSubmitted: Int
    let fxSourceUpdates: Int
    let fxCompositeFrames: Int
    let gpuTimeSamples: Int
    let gpuTimeTotalMs: Double
}

struct PerformanceSample: Codable {
    let second: Double
    let cpuPercentOfOneCore: Double
    let cpuPercentOfAllCores: Double
    let physicalFootprintMB: Double
    let residentMemoryMB: Double
    let systemGPUDeviceUtilizationPercent: Double?
    let systemGPURendererUtilizationPercent: Double?
    let systemGPUTilerUtilizationPercent: Double?
    let gpuInUseSystemMemoryMB: Double?
    let renderFPS: Double
    let activeRenderFPS: Double
    let captureFPS: Double
    let compositeFPS: Double
    let fxSourceUpdatesPerSecond: Double
    let gpuCommandAverageMs: Double?
}

struct PerformanceSummary: Codable {
    let samplingIntervalSeconds: Double
    let durationSeconds: Double
    let sampleCount: Int
    let logicalCPUCount: Int
    let physicalMemoryGB: Double
    let samples: [PerformanceSample]
    let averageCPUPercentOfOneCore: Double
    let peakCPUPercentOfOneCore: Double
    let averageCPUPercentOfAllCores: Double
    let peakCPUPercentOfAllCores: Double
    let averagePhysicalFootprintMB: Double
    let peakPhysicalFootprintMB: Double
    let averageResidentMemoryMB: Double
    let peakResidentMemoryMB: Double
    let averageSystemGPUDeviceUtilizationPercent: Double?
    let peakSystemGPUDeviceUtilizationPercent: Double?
    let averageGpuInUseSystemMemoryMB: Double?
    let averageRenderFPS: Double
    let minRenderFPS: Double
    let averageActiveRenderFPS: Double
    let minActiveRenderFPS: Double
    let averageCaptureFPS: Double
    let minCaptureFPS: Double
    let averageCompositeFPS: Double
    let averageGPUTimePerCommandBufferMs: Double?
    let notes: [String]
}

private struct ProcessUsage {
    let cpuSeconds: Double
    let physicalFootprintBytes: UInt64
    let residentBytes: UInt64

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func current() -> ProcessUsage? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V2, rebound)
            }
        }
        guard result == 0 else { return nil }
        // ri_user_time/ri_system_time are in mach absolute-time ticks, not
        // nanoseconds (on Apple Silicon 24 MHz → ~41.67 ns/tick).
        let nanoseconds = Double(info.ri_user_time + info.ri_system_time)
            * Double(timebase.numer) / Double(max(timebase.denom, 1))
        return ProcessUsage(
            cpuSeconds: nanoseconds / 1_000_000_000.0,
            physicalFootprintBytes: info.ri_phys_footprint,
            residentBytes: info.ri_resident_size
        )
    }
}

private struct SystemGPUUsage {
    let devicePercent: Double?
    let rendererPercent: Double?
    let tilerPercent: Double?
    let inUseSystemMemoryMB: Double?

    static func current() -> SystemGPUUsage {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator") else {
            return SystemGPUUsage(devicePercent: nil, rendererPercent: nil, tilerPercent: nil, inUseSystemMemoryMB: nil)
        }
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return SystemGPUUsage(devicePercent: nil, rendererPercent: nil, tilerPercent: nil, inUseSystemMemoryMB: nil)
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dictionary = properties?.takeRetainedValue() as? [String: Any],
                  let stats = dictionary["PerformanceStatistics"] as? [String: Any] else {
                continue
            }
            func number(_ key: String) -> Double? {
                if let value = stats[key] as? NSNumber { return value.doubleValue }
                if let value = stats[key] as? Int { return Double(value) }
                return nil
            }
            return SystemGPUUsage(
                devicePercent: number("Device Utilization %"),
                rendererPercent: number("Renderer Utilization %"),
                tilerPercent: number("Tiler Utilization %"),
                inUseSystemMemoryMB: number("In use system memory").map { $0 / 1_048_576.0 }
            )
        }
        return SystemGPUUsage(devicePercent: nil, rendererPercent: nil, tilerPercent: nil, inUseSystemMemoryMB: nil)
    }
}

/// Samples process CPU/memory, system-wide GPU statistics (IOAccelerator),
/// and application frame/GPU timing once per second. All sampling runs on the
/// main run loop alongside the app's normal work.
final class PerformanceMonitor {
    let interval: TimeInterval
    let provider: () -> PerformanceContext

    private let startWallTime: CFTimeInterval
    private var timer: Timer?
    private var samples: [PerformanceSample] = []
    private var lastWallTime: CFTimeInterval
    private var lastCPUUsage: ProcessUsage?
    private var lastContext: PerformanceContext?
    private var lastGPUTimeSampleCount: Int
    private var lastGPUTimeTotalMs: Double
    private let cpuCount: Int
    private let physicalMemoryGB: Double
    private(set) var isRunning = false

    init(interval: TimeInterval = 1.0, provider: @escaping () -> PerformanceContext) {
        self.interval = interval
        self.provider = provider
        self.startWallTime = CACurrentMediaTime()
        self.lastWallTime = startWallTime
        self.lastCPUUsage = ProcessUsage.current()
        let initialContext = provider()
        self.lastContext = initialContext
        self.lastGPUTimeSampleCount = initialContext.gpuTimeSamples
        self.lastGPUTimeTotalMs = initialContext.gpuTimeTotalMs
        self.cpuCount = max(ProcessInfo.processInfo.activeProcessorCount, 1)
        self.physicalMemoryGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            guard let self, self.isRunning else { return }
            self.takeSample()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @discardableResult
    func stop() -> PerformanceSummary {
        isRunning = false
        timer?.invalidate()
        timer = nil
        // Include a final partial interval when it is at least 0.25 s long;
        // avoids a noisy tiny sample caused by shutdown timing.
        let now = CACurrentMediaTime()
        if now - lastWallTime >= 0.25, lastCPUUsage != nil, lastContext != nil {
            takeSample()
        }
        let duration = CACurrentMediaTime() - startWallTime
        return makeSummary(duration: duration)
    }

    private func takeSample() {
        guard let usage = ProcessUsage.current(), let previousUsage = lastCPUUsage, let previousContext = lastContext else {
            return
        }
        let now = CACurrentMediaTime()
        let dt = now - lastWallTime
        guard dt > 0.01 else { return }

        let cpuPercent = max(0, (usage.cpuSeconds - previousUsage.cpuSeconds) / dt * 100.0)
        let context = provider()
        let gpu = SystemGPUUsage.current()
        let deltaSamples = context.gpuTimeSamples - lastGPUTimeSampleCount
        let deltaGPUTime = context.gpuTimeTotalMs - lastGPUTimeTotalMs
        let gpuCommandMs: Double? = deltaSamples > 0 ? max(0, deltaGPUTime / Double(deltaSamples)) : nil

        let sample = PerformanceSample(
            second: now - startWallTime,
            cpuPercentOfOneCore: cpuPercent,
            cpuPercentOfAllCores: cpuPercent / Double(cpuCount),
            physicalFootprintMB: Double(usage.physicalFootprintBytes) / 1_048_576.0,
            residentMemoryMB: Double(usage.residentBytes) / 1_048_576.0,
            systemGPUDeviceUtilizationPercent: gpu.devicePercent,
            systemGPURendererUtilizationPercent: gpu.rendererPercent,
            systemGPUTilerUtilizationPercent: gpu.tilerPercent,
            gpuInUseSystemMemoryMB: gpu.inUseSystemMemoryMB,
            renderFPS: Double(context.framesPresented - previousContext.framesPresented) / dt,
            activeRenderFPS: Double(context.activeRenderTicks - previousContext.activeRenderTicks) / dt,
            captureFPS: Double(context.captureSubmitted - previousContext.captureSubmitted) / dt,
            compositeFPS: Double(context.fxCompositeFrames - previousContext.fxCompositeFrames) / dt,
            fxSourceUpdatesPerSecond: Double(context.fxSourceUpdates - previousContext.fxSourceUpdates) / dt,
            gpuCommandAverageMs: gpuCommandMs
        )
        samples.append(sample)
        lastWallTime = now
        lastCPUUsage = usage
        lastContext = context
        lastGPUTimeSampleCount = context.gpuTimeSamples
        lastGPUTimeTotalMs = context.gpuTimeTotalMs
    }

    private func makeSummary(duration: Double) -> PerformanceSummary {
        let cpu = samples.map(\.cpuPercentOfOneCore)
        let footprint = samples.map(\.physicalFootprintMB)
        let resident = samples.map(\.residentMemoryMB)
        let gpuDevice = samples.compactMap(\.systemGPUDeviceUtilizationPercent)
        let gpuMemory = samples.compactMap(\.gpuInUseSystemMemoryMB)
        let renderFPS = samples.map(\.renderFPS)
        // Idle-skipped seconds have zero active ticks; exclude them so this
        // metric measures smoothness during active seconds only.
        let activeRenderFPS = samples.map(\.activeRenderFPS).filter { $0 > 0 }
        let captureFPS = samples.map(\.captureFPS)
        let compositeFPS = samples.map(\.compositeFPS)
        let gpuMs = samples.compactMap(\.gpuCommandAverageMs)

        func average(_ values: [Double]) -> Double {
            values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        }
        func peak(_ values: [Double]) -> Double? { values.max() }

        let notes = [
            "CPU is proc_pid_rusage user+system delta divided by wall time: 100% = one fully busy core; all-cores percent divides by activeProcessorCount.",
            "Memory is proc_pid_rusage: physical footprint (Activity Monitor style) and RSS.",
            "System GPU percentages come from IOKit IOAccelerator PerformanceStatistics (Device/Renderer/Tiler Utilization %); they are system-wide and include WindowServer and other running apps.",
            "Render FPS is presented drawables/s; capture FPS is captured frames submitted into the handoff/s; composite FPS is GPU composite passes/s.",
            "gpuCommandAverageMs is MTLCommandBuffer.gpuEndTime−gpuStartTime across completed command buffers in the interval (app Metal work only). It excludes WindowServer compositing."
        ]
        return PerformanceSummary(
            samplingIntervalSeconds: interval,
            durationSeconds: duration,
            sampleCount: samples.count,
            logicalCPUCount: cpuCount,
            physicalMemoryGB: physicalMemoryGB,
            samples: samples,
            averageCPUPercentOfOneCore: average(cpu),
            peakCPUPercentOfOneCore: peak(cpu) ?? 0,
            averageCPUPercentOfAllCores: average(cpu) / Double(cpuCount),
            peakCPUPercentOfAllCores: (peak(cpu) ?? 0) / Double(cpuCount),
            averagePhysicalFootprintMB: average(footprint),
            peakPhysicalFootprintMB: peak(footprint) ?? 0,
            averageResidentMemoryMB: average(resident),
            peakResidentMemoryMB: peak(resident) ?? 0,
            averageSystemGPUDeviceUtilizationPercent: gpuDevice.isEmpty ? nil : average(gpuDevice),
            peakSystemGPUDeviceUtilizationPercent: peak(gpuDevice),
            averageGpuInUseSystemMemoryMB: gpuMemory.isEmpty ? nil : average(gpuMemory),
            averageRenderFPS: average(renderFPS),
            minRenderFPS: renderFPS.min() ?? 0,
            averageActiveRenderFPS: average(activeRenderFPS),
            minActiveRenderFPS: activeRenderFPS.min() ?? 0,
            averageCaptureFPS: average(captureFPS),
            minCaptureFPS: captureFPS.min() ?? 0,
            averageCompositeFPS: average(compositeFPS),
            averageGPUTimePerCommandBufferMs: gpuMs.isEmpty ? nil : average(gpuMs),
            notes: notes + [
                "activeRenderFPS counts display-link ticks that were not idle-skipped; it measures smoothness while visuals are active. renderFPS counts only presented drawables and therefore includes idle/steady-state presentation skips."
            ]
        )
    }
}
