import Foundation

public struct AudioAnalysisFrame: Equatable, Sendable {
    public let timestampSeconds: Double
    public let bandRMS: Float
    public let bandRMSdB: Float
    public let adaptiveBaseline: Float
    public let dynamicThreshold: Float
    public let transientExcess: Float
    public let pulse: Double
    public let triggered: Bool
    public let rejectedByRefractory: Bool
    public let triggerCount: Int
}

public struct AudioAnalyzerSnapshot: Codable, Equatable, Sendable {
    public let sampleRate: Double
    public let tuning: AudioResponseTuning
    public let framesEmitted: Int
    public let samplesProcessed: Int
    public let triggerCount: Int
    public let refractoryRejectedFrames: Int
    public let lastBandRMS: Float
    public let lastBandRMSdB: Float
    public let lastAdaptiveBaseline: Float
    public let lastDynamicThreshold: Float
    public let lastPulse: Double
    public let maxBandRMS: Float
    public let maxPulse: Double
    public let firstTriggerTimeSeconds: Double?
    public let triggerTimesSeconds: [Double]
}

/// Real-time low-frequency response chain:
///
/// PCM mono → 60–110 Hz configurable 4th-order band-pass → 30 ms sliding RMS
/// → adaptive baseline/noise floor + dynamic threshold + confirmation + refractory
/// → adaptive-strength trigger → sample-rate-independent TransientPulseEnvelope.
///
/// `process(samples:)` and `updateTuning(_:)` are thread-safe. The audio queue is
/// the only caller in the app; the main thread may update sensitivity/attack/
/// release at any time.
public final class AudioReactiveAnalyzer {
    public let sampleRate: Double
    private let lock = NSLock()
    private var tuning: AudioResponseTuning

    private var bandPass: BandPassFilter
    private var windowSamples: Int
    private var hopSamples: Int
    private var rmsRing: [Double]
    private var rmsRingIndex: Int = 0
    private var rmsSquareSum: Double = 0
    private var filteredSamples: Int = 0
    private var hopCounter: Int = 0

    private var timeSeconds: Double = 0
    private var sinceLastTrigger: Double = 10
    private var baseline: Double = 0
    private var noiseFloorDB: Double = -80
    private var envelope = TransientPulseEnvelope()
    private var confirmCount: Int = 0
    private var armed: Bool = true
    private var lastPeakRMS: Double = 0

    private var framesEmitted: Int = 0
    private var samplesProcessed: Int = 0
    private var triggerCount: Int = 0
    private var refractoryRejectedFrames: Int = 0
    private var triggerTimes: [Double] = []
    private var lastBandRMS: Float = 0
    private var lastBandRMSdB: Float = -140
    private var lastBaseline: Float = 0
    private var lastThreshold: Float = 0
    private var maxBandRMS: Float = 0
    private var maxPulse: Double = 0

    public init(sampleRate: Double, tuning: AudioResponseTuning = AudioResponseTuning()) {
        self.sampleRate = max(sampleRate, 8_000)
        self.tuning = tuning.clamped()
        self.windowSamples = 1
        self.hopSamples = 1
        self.rmsRing = [0]
        self.bandPass = BandPassFilter(sampleRate: self.sampleRate, lowCutHz: self.tuning.lowCutHz, highCutHz: self.tuning.highCutHz)
        configurePipeline(resetCounters: false)
    }

    public func currentTuning() -> AudioResponseTuning {
        lock.lock()
        defer { lock.unlock() }
        return tuning
    }

    /// Called from the UI/main thread to adjust response sensitivity, attack,
    /// release or any other tuning field while audio continues to stream.
    public func updateTuning(_ newTuning: AudioResponseTuning) {
        lock.lock()
        defer { lock.unlock() }
        let clamped = newTuning.clamped()
        let old = tuning
        tuning = clamped
        let structuralChange = old.lowCutHz != clamped.lowCutHz
            || old.highCutHz != clamped.highCutHz
            || old.rmsWindowMs != clamped.rmsWindowMs
            || old.hopMs != clamped.hopMs
        if structuralChange {
            configurePipeline(resetCounters: false)
        }
    }

    private func configurePipeline(resetCounters: Bool) {
        windowSamples = max(1, Int((tuning.rmsWindowMs / 1000.0 * sampleRate).rounded()))
        hopSamples = max(1, Int((tuning.hopMs / 1000.0 * sampleRate).rounded()))
        bandPass.configure(sampleRate: sampleRate, lowCutHz: tuning.lowCutHz, highCutHz: tuning.highCutHz)
        bandPass.reset()
        rmsRing = [Double](repeating: 0, count: windowSamples)
        rmsRingIndex = 0
        rmsSquareSum = 0
        filteredSamples = 0
        // Emit the first frame as soon as the RMS window has filled.
        hopCounter = hopSamples
        baseline = 0
        noiseFloorDB = -80
        timeSeconds = 0
        sinceLastTrigger = 10
        envelope.reset()
        confirmCount = 0
        armed = true
        lastPeakRMS = 0
        if resetCounters {
            framesEmitted = 0
            samplesProcessed = 0
            triggerCount = 0
            refractoryRejectedFrames = 0
            triggerTimes.removeAll()
            lastBandRMS = 0
            lastBandRMSdB = -140
            lastBaseline = 0
            lastThreshold = 0
            maxBandRMS = 0
            maxPulse = 0
        }
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        configurePipeline(resetCounters: true)
    }

    /// Feed mono PCM samples. Returns zero or more analysis frames; each frame
    /// corresponds to one hop (default 5 ms at 48 kHz) after an RMS window.
    public func process(samples: [Float]) -> [AudioAnalysisFrame] {
        guard !samples.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }

        var output: [AudioAnalysisFrame] = []
        output.reserveCapacity(samples.count / max(hopSamples, 1) + 1)
        for sample in samples {
            samplesProcessed += 1
            let filtered = bandPass.process(sample)
            let square = filtered * filtered
            rmsSquareSum += square - rmsRing[rmsRingIndex]
            rmsRing[rmsRingIndex] = square
            rmsRingIndex += 1
            if rmsRingIndex == windowSamples { rmsRingIndex = 0 }
            filteredSamples += 1

            guard filteredSamples >= windowSamples else { continue }
            hopCounter += 1
            guard hopCounter >= hopSamples else { continue }
            hopCounter = 0
            let rms = sqrt(max(rmsSquareSum, 0) / Double(windowSamples))
            output.append(makeFrame(rms: rms))
        }
        return output
    }

    private func makeFrame(rms: Double) -> AudioAnalysisFrame {
        let hopSeconds = Double(hopSamples) / sampleRate
        timeSeconds += hopSeconds
        sinceLastTrigger += hopSeconds

        // Fast baseline adaptation during warm-up prevents a stationary tone at
        // startup from producing a single spurious trigger.
        let warmup = timeSeconds * 1000.0 < tuning.warmupMs
        let riseTime = warmup ? 0.040 : tuning.baselineRiseMs / 1000.0
        let tau = rms > baseline ? riseTime : tuning.baselineFallMs / 1000.0
        baseline += (rms - baseline) * (1.0 - exp(-hopSeconds / max(tau, 1e-4)))

        let levelDB = 20.0 * log10(max(rms, 1e-7))
        if levelDB < noiseFloorDB {
            noiseFloorDB += (levelDB - noiseFloorDB) * 0.45
        } else {
            noiseFloorDB += tuning.noiseFloorRiseDbPerSecond * hopSeconds
        }
        noiseFloorDB = min(noiseFloorDB, levelDB - 3.0)
        noiseFloorDB = max(-90.0, min(noiseFloorDB, 20.0))
        let gate = pow(10.0, (noiseFloorDB + tuning.noiseGateDb) / 20.0)
        let ratioThreshold = max(1.22, 1.85 - 0.45 * tuning.sensitivity)
        let dynamicThreshold = max(baseline * ratioThreshold, gate)

        envelope.step(
            deltaTime: hopSeconds,
            attackSeconds: tuning.attackMs / 1000.0,
            releaseSeconds: tuning.releaseMs / 1000.0
        )

        if !armed {
            let decayedBelowHold = rms < max(gate, lastPeakRMS * 0.55)
            if sinceLastTrigger > 1.2 || (envelope.value > 0 && decayedBelowHold) {
                armed = true
                confirmCount = 0
            }
        }

        var triggered = false
        var rejected = false
        var transientExcess: Float = 0
        if !warmup && armed && rms > dynamicThreshold && rms > tuning.minimumBandRMS {
            if sinceLastTrigger >= tuning.refractoryMs / 1000.0 {
                confirmCount += 1
                if confirmCount >= tuning.confirmFrames {
                    let excess = (rms - dynamicThreshold) / max(rms, 1e-6)
                    transientExcess = Float(excess)
                    let strengthBase = max(0.30, 0.55 + excess * 1.2 * tuning.sensitivity)
                    let sensitivityScale = min(1.0, 0.55 + 0.45 * tuning.sensitivity)
                    let amplitude = min(1.0, max(0.0, strengthBase * sensitivityScale))
                    envelope.trigger(
                        amplitude: amplitude,
                        delaySeconds: tuning.peakAlignmentDelayMs / 1000.0
                    )
                    triggerCount += 1
                    triggerTimes.append(timeSeconds)
                    lastPeakRMS = rms
                    armed = false
                    confirmCount = 0
                    sinceLastTrigger = 0
                    triggered = true
                }
            } else {
                rejected = true
                if confirmCount == 0 {
                    refractoryRejectedFrames += 1
                }
                confirmCount = 0
            }
        } else {
            confirmCount = 0
        }

        let pulse = envelope.value
        framesEmitted += 1
        lastBandRMS = Float(rms)
        lastBandRMSdB = Float(levelDB)
        lastBaseline = Float(baseline)
        lastThreshold = Float(dynamicThreshold)
        maxBandRMS = max(maxBandRMS, Float(rms))
        maxPulse = max(maxPulse, pulse)

        return AudioAnalysisFrame(
            timestampSeconds: timeSeconds,
            bandRMS: Float(rms),
            bandRMSdB: Float(levelDB),
            adaptiveBaseline: Float(baseline),
            dynamicThreshold: Float(dynamicThreshold),
            transientExcess: transientExcess,
            pulse: pulse,
            triggered: triggered,
            rejectedByRefractory: rejected,
            triggerCount: triggerCount
        )
    }

    public func snapshot() -> AudioAnalyzerSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return AudioAnalyzerSnapshot(
            sampleRate: sampleRate,
            tuning: tuning,
            framesEmitted: framesEmitted,
            samplesProcessed: samplesProcessed,
            triggerCount: triggerCount,
            refractoryRejectedFrames: refractoryRejectedFrames,
            lastBandRMS: lastBandRMS,
            lastBandRMSdB: lastBandRMSdB,
            lastAdaptiveBaseline: lastBaseline,
            lastDynamicThreshold: lastThreshold,
            lastPulse: envelope.value,
            maxBandRMS: maxBandRMS,
            maxPulse: maxPulse,
            firstTriggerTimeSeconds: triggerTimes.first,
            triggerTimesSeconds: triggerTimes
        )
    }
}
