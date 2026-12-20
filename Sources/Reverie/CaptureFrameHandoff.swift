import CoreMedia
import CoreVideo
import CoreGraphics
import Foundation
import QuartzCore

struct CapturedFrame {
    let pixelBuffer: CVPixelBuffer
    let presentationTime: CMTime
    let sequence: UInt64
    let receivedAt: CFTimeInterval
    let sourceDisplayTime: CFTimeInterval?
    let dirtyRects: [CGRect]
}

struct CaptureHandoffSnapshot: Codable {
    let submitted: Int
    let replacedPending: Int
    let consumedByRenderer: Int
    let lastSubmittedSequence: UInt64
    let lastConsumedSequence: UInt64
    let hasPendingFrame: Bool
}

/// One-slot, lock-protected handoff between the ScreenCaptureKit callback queue
/// and the 60 Hz render loop. Capture never waits for rendering. If two source
/// frames arrive before the renderer takes one, the older pending frame is
/// replaced (and counted), preventing unbounded latency or memory growth.
final class CaptureFrameHandoff {
    private struct State {
        var pending: CapturedFrame?
        var submitted = 0
        var replacedPending = 0
        var consumed = 0
        var lastConsumedSequence: UInt64 = 0
    }

    private let lock = NSLock()
    private var state = State()

    func submit(
        pixelBuffer: CVPixelBuffer,
        presentationTime: CMTime,
        sourceDisplayTime: CFTimeInterval? = nil,
        dirtyRects: [CGRect] = []
    ) {
        lock.lock()
        if state.pending != nil {
            state.replacedPending += 1
        }
        state.submitted += 1
        let sequence = UInt64(state.submitted)
        state.pending = CapturedFrame(
            pixelBuffer: pixelBuffer,
            presentationTime: presentationTime,
            sequence: sequence,
            receivedAt: CACurrentMediaTime(),
            sourceDisplayTime: sourceDisplayTime,
            dirtyRects: dirtyRects
        )
        lock.unlock()
    }

    /// Returns the newest unconsumed frame, if any. Called only by the render
    /// thread (the main run loop in this PoC).
    func takeLatestIfNew() -> CapturedFrame? {
        lock.lock()
        guard let frame = state.pending else {
            lock.unlock()
            return nil
        }
        state.pending = nil
        state.consumed += 1
        state.lastConsumedSequence = frame.sequence
        lock.unlock()
        return frame
    }

    func snapshot() -> CaptureHandoffSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return CaptureHandoffSnapshot(
            submitted: state.submitted,
            replacedPending: state.replacedPending,
            consumedByRenderer: state.consumed,
            lastSubmittedSequence: UInt64(state.submitted),
            lastConsumedSequence: state.lastConsumedSequence,
            hasPendingFrame: state.pending != nil
        )
    }
}
