import XCTest
@testable import PulseEdgeCore

final class AudioReactiveAnalyzerTests: XCTestCase {
    // MARK: - Helpers

    private func renderKickTrain(
        sampleRate: Double = 48_000,
        duration: Double = 4.6,
        bpm: Double = 120,
        start: Double = 0.4,
        beats: Int = 8,
        kickAmplitude: Float = 0.65,
        includeOffBand: Bool = true
    ) -> [Float] {
        var samples = [Float](repeating: 0, count: Int(duration * sampleRate))
        for index in 0..<samples.count {
            let t = Double(index) / sampleRate
            if includeOffBand {
                samples[index] += 0.12 * Float(sin(2 * Double.pi * 1_000 * t))
                samples[index] += 0.08 * Float(sin(2 * Double.pi * 30 * t))
                samples[index] += 0.06 * Float(sin(2 * Double.pi * 300 * t))
            }
        }
        let interval = 60.0 / bpm
        for beat in 0..<beats {
            let startTime = start + Double(beat) * interval
            let startIndex = Int(startTime * sampleRate)
            let kickLength = Int(0.28 * sampleRate)
            for offset in 0..<kickLength {
                let index = startIndex + offset
                guard index < samples.count else { break }
                let local = Double(offset) / sampleRate
                let envelope = exp(-local / 0.07)
                let frequency = 80.0 - 6.0 * min(local / 0.12, 1.0)
                samples[index] += kickAmplitude * Float(envelope * sin(2 * Double.pi * frequency * local))
            }
            if includeOffBand {
                // Off-band hi-hat/melody transient at twice the beat rate.
                for hat in 0..<2 {
                    let hatStart = Int((startTime + Double(hat) * 0.25) * sampleRate)
                    let hatLength = Int(0.045 * sampleRate)
                    for offset in 0..<hatLength {
                        let index = hatStart + offset
                        guard index < samples.count else { break }
                        let local = Double(offset) / sampleRate
                        samples[index] += 0.16 * Float(exp(-local / 0.012) * sin(2 * Double.pi * 1_200 * local))
                    }
                }
            }
        }
        return samples
    }

    private func run(_ analyzer: AudioReactiveAnalyzer, samples: [Float], chunkSize: Int = 2048) -> [AudioAnalysisFrame] {
        var frames: [AudioAnalysisFrame] = []
        var index = 0
        while index < samples.count {
            let end = min(index + chunkSize, samples.count)
            frames.append(contentsOf: analyzer.process(samples: Array(samples[index..<end])))
            index = end
        }
        return frames
    }

    // MARK: - Filter and RMS

    func testBandPassPasses80HzAndRejectsOutOfBandTones() {
        let sampleRate = 48_000.0
        func steadyRMSEstimate(frequency: Double) -> Double {
            var filter = BandPassFilter(sampleRate: sampleRate, lowCutHz: 60, highCutHz: 110)
            var sum = 0.0
            var count = 0
            for index in 0..<Int(1.0 * sampleRate) {
                let t = Double(index) / sampleRate
                let filtered = filter.process(0.5 * Float(sin(2 * Double.pi * frequency * t)))
                if index >= Int(0.5 * sampleRate) {
                    sum += filtered * filtered
                    count += 1
                }
            }
            return sqrt(sum / Double(count))
        }

        let inBand = steadyRMSEstimate(frequency: 80)
        let subBand = steadyRMSEstimate(frequency: 30)
        let aboveBand = steadyRMSEstimate(frequency: 300)
        XCTAssertGreaterThan(inBand, 0.20)
        XCTAssertLessThan(subBand, 0.03)
        XCTAssertLessThan(aboveBand, 0.03)
        XCTAssertGreaterThan(inBand / max(subBand, 1e-9), 10)
        XCTAssertGreaterThan(inBand / max(aboveBand, 1e-9), 10)
    }

    func testSlidingRMSWindowIsSampleRateIndependent() {
        let sampleRate = 48_000.0
        var analyzer = AudioReactiveAnalyzer(sampleRate: sampleRate)
        let tone = TestSignals.sine(frequencyHz: 80, sampleRate: sampleRate, amplitude: 0.5, durationSeconds: 0.8)
        let frames = analyzer.process(samples: tone)
        XCTAssertGreaterThan(frames.count, 100)
        let stable = frames.suffix(20).map(\.bandRMS)
        let average = stable.reduce(0, +) / Float(stable.count)
        // Band-passed 80 Hz sine with amplitude 0.5 has RMS around 0.35.
        XCTAssertGreaterThan(average, 0.14)
        XCTAssertLessThan(average, 0.32)
    }

    // MARK: - Transient response

    func test120BPMKickTrainTriggersForEachBeatAndNotForOffBandContent() {
        let analyzer = AudioReactiveAnalyzer(sampleRate: 48_000)
        let frames = run(analyzer, samples: renderKickTrain())
        let triggers = frames.filter(\.triggered)
        let snapshot = analyzer.snapshot()
        XCTAssertEqual(snapshot.tuning.lowCutHz, 60)
        XCTAssertEqual(snapshot.tuning.highCutHz, 110)
        XCTAssertEqual(snapshot.tuning.rmsWindowMs, 30)
        XCTAssertEqual(snapshot.tuning.attackMs, 30)
        XCTAssertEqual(snapshot.tuning.releaseMs, 220)
        XCTAssertGreaterThanOrEqual(triggers.count, 7, "eight 0.5 s beats should each produce a trigger")
        XCTAssertLessThanOrEqual(triggers.count, 8, "no extra triggers from out-of-band tones/hats")
        let intervals = zip(triggers.dropFirst(), triggers).map { $0.timestampSeconds - $1.timestampSeconds }
        if !intervals.isEmpty {
            let average = intervals.reduce(0, +) / Double(intervals.count)
            XCTAssertEqual(average, 0.5, accuracy: 0.03)
        }
        XCTAssertGreaterThan(snapshot.maxPulse, 0.85)
        // Pulse rises after the low-band RMS peak because of delay+attack.
        let firstTrigger = triggers[0].timestampSeconds
        let rmsWindow = frames.filter { $0.timestampSeconds >= firstTrigger - 0.060 && $0.timestampSeconds <= firstTrigger + 0.12 }
        let pulseWindow = frames.filter { $0.timestampSeconds >= firstTrigger && $0.timestampSeconds <= firstTrigger + 0.30 }
        let rmsPeak = rmsWindow.max(by: { $0.bandRMS < $1.bandRMS })
        let pulsePeak = pulseWindow.max(by: { $0.pulse < $1.pulse })
        XCTAssertNotNil(rmsPeak)
        XCTAssertNotNil(pulsePeak)
        if let rmsPeak, let pulsePeak {
            XCTAssertGreaterThan(triggers[0].transientExcess, 0)
            XCTAssertGreaterThan(pulsePeak.pulse, 0.70)
            XCTAssertGreaterThan(pulsePeak.timestampSeconds - firstTrigger, 0.04)
            XCTAssertLessThan(pulsePeak.timestampSeconds - firstTrigger, 0.11)
            XCTAssertGreaterThan(pulsePeak.timestampSeconds, rmsPeak.timestampSeconds - 0.035)
            print("Pulse lag: trigger→pulsePeak=\(pulsePeak.timestampSeconds - firstTrigger)s, rmsPeak→pulsePeak=\(pulsePeak.timestampSeconds - rmsPeak.timestampSeconds)s")
        }
    }

    func testFullBandTonesAloneDoNotTrigger() {
        let sampleRate = 48_000.0
        for (frequency, amplitude) in [(1_000.0, Float(0.8)), (300.0, Float(0.7)), (30.0, Float(0.7)), (80.0, Float(0.5))] {
            let analyzer = AudioReactiveAnalyzer(sampleRate: sampleRate)
            let samples = TestSignals.sine(frequencyHz: frequency, sampleRate: sampleRate, amplitude: amplitude, durationSeconds: 2.5)
            _ = analyzer.process(samples: samples)
            let snapshot = analyzer.snapshot()
            XCTAssertEqual(snapshot.triggerCount, 0, "steady \(frequency) Hz tone must not act as a beat detector")
        }
        let silence = AudioReactiveAnalyzer(sampleRate: sampleRate)
        _ = silence.process(samples: [Float](repeating: 0, count: Int(sampleRate * 2.0)))
        XCTAssertEqual(silence.snapshot().triggerCount, 0)
    }

    func testRefractoryProtectionAndReArmPreventDoubleTriggers() {
        let sampleRate = 48_000.0
        var tuning = AudioResponseTuning()
        tuning.refractoryMs = 400
        let analyzer = AudioReactiveAnalyzer(sampleRate: sampleRate, tuning: tuning)
        // Rapid low-frequency bursts 150 ms apart with a deliberately long
        // 400 ms refractory guard: several bursts must be rejected, while a
        // later isolated burst re-arms and triggers again.
        var samples = [Float](repeating: 0, count: Int(2.3 * sampleRate))
        for burst in 0..<5 {
            let start = Int((0.4 + Double(burst) * 0.15) * sampleRate)
            for offset in 0..<Int(0.11 * sampleRate) {
                let local = Double(offset) / sampleRate
                samples[start + offset] += 0.65 * Float(exp(-local / 0.05) * sin(2 * Double.pi * 80 * local))
            }
        }
        let lateStart = Int(1.75 * sampleRate)
        for offset in 0..<Int(0.2 * sampleRate) {
            let local = Double(offset) / sampleRate
            samples[lateStart + offset] += 0.65 * Float(exp(-local / 0.07) * sin(2 * Double.pi * 80 * local))
        }
        _ = analyzer.process(samples: samples)
        let snapshot = analyzer.snapshot()
        XCTAssertGreaterThan(snapshot.refractoryRejectedFrames, 0)
        XCTAssertGreaterThanOrEqual(snapshot.triggerCount, 2)
        XCTAssertGreaterThanOrEqual(snapshot.triggerCount, 2)
        XCTAssertLessThan(snapshot.triggerCount, 5)
        if snapshot.triggerTimesSeconds.count >= 2 {
            let intervals = zip(snapshot.triggerTimesSeconds.dropFirst(), snapshot.triggerTimesSeconds).map { $0 - $1 }
            for interval in intervals {
                XCTAssertGreaterThanOrEqual(interval, 0.39)
            }
        }
    }

    func testSensitivityRaisesWeakKickResponse() {
        let sampleRate = 48_000.0
        let weak = renderKickTrain(duration: 3.6, beats: 6, kickAmplitude: 0.12, includeOffBand: false)
        var low = AudioResponseTuning()
        low.sensitivity = 0.5
        var high = AudioResponseTuning()
        high.sensitivity = 2.5
        let lowAnalyzer = AudioReactiveAnalyzer(sampleRate: sampleRate, tuning: low)
        let highAnalyzer = AudioReactiveAnalyzer(sampleRate: sampleRate, tuning: high)
        _ = lowAnalyzer.process(samples: weak)
        _ = highAnalyzer.process(samples: weak)
        let lowSnapshot = lowAnalyzer.snapshot()
        let highSnapshot = highAnalyzer.snapshot()
        XCTAssertGreaterThanOrEqual(highSnapshot.triggerCount, lowSnapshot.triggerCount)
        XCTAssertGreaterThan(highSnapshot.maxPulse, lowSnapshot.maxPulse)
    }

    func testRuntimeTuningUpdateChangesAttackReleaseWithoutRestart() {
        let sampleRate = 48_000.0
        let analyzer = AudioReactiveAnalyzer(sampleRate: sampleRate)
        let samples = renderKickTrain(duration: 1.5, beats: 2, includeOffBand: false)
        _ = analyzer.process(samples: Array(samples[0..<Int(1.3 * sampleRate)]))
        let before = analyzer.snapshot()
        XCTAssertGreaterThanOrEqual(before.triggerCount, 1)

        var tuning = before.tuning
        tuning.sensitivity = 2.2
        tuning.attackMs = 10
        tuning.releaseMs = 70
        analyzer.updateTuning(tuning)
        let immediate = analyzer.snapshot()
        XCTAssertEqual(immediate.tuning.sensitivity, 2.2)
        XCTAssertEqual(immediate.tuning.attackMs, 10)
        XCTAssertEqual(immediate.tuning.releaseMs, 70)

        // A later isolated kick under the new tuning must trigger; its tail
        // should decay faster than the old 220 ms release would allow.
        var later = [Float](repeating: 0, count: Int(1.0 * sampleRate))
        for offset in 0..<Int(0.25 * sampleRate) {
            let local = Double(offset) / sampleRate
            later[Int(0.3 * sampleRate) + offset] += 0.65 * Float(exp(-local / 0.07) * sin(2 * Double.pi * 80 * local))
        }
        let frames = analyzer.process(samples: later)
        let after = analyzer.snapshot()
        XCTAssertGreaterThan(after.triggerCount, before.triggerCount)
        if let trigger = frames.first(where: \.triggered) {
            let tail = frames.first(where: { $0.timestampSeconds >= trigger.timestampSeconds + 0.25 })?.pulse ?? 1
            XCTAssertLessThan(tail, 0.25, "70 ms release must have decayed far below the old 220 ms tail")
        }
    }

    func testAnalyzerIsSampleRateIndependent() {
        let sr44 = 44_100.0
        let sr48 = 48_000.0
        let a44 = AudioReactiveAnalyzer(sampleRate: sr44)
        let a48 = AudioReactiveAnalyzer(sampleRate: sr48)
        _ = a44.process(samples: renderKickTrain(sampleRate: sr44, duration: 3.6, beats: 6))
        _ = a48.process(samples: renderKickTrain(sampleRate: sr48, duration: 3.6, beats: 6))
        let s44 = a44.snapshot()
        let s48 = a48.snapshot()
        XCTAssertGreaterThanOrEqual(s44.triggerCount, 5)
        XCTAssertGreaterThanOrEqual(s48.triggerCount, 5)
        XCTAssertLessThanOrEqual(abs(s44.triggerCount - s48.triggerCount), 1)
        XCTAssertEqual(s44.maxPulse, s48.maxPulse, accuracy: 0.12)
    }

    func testTuningDecodesPartialJSONWithDefaults() throws {
        let data = Data("{\"sensitivity\": 1.8, \"attackMs\": 25, \"releaseMs\": 200}".utf8)
        let tuning = try JSONDecoder().decode(AudioResponseTuning.self, from: data)
        XCTAssertEqual(tuning.sensitivity, 1.8)
        XCTAssertEqual(tuning.attackMs, 25)
        XCTAssertEqual(tuning.releaseMs, 200)
        XCTAssertEqual(tuning.lowCutHz, 60)
        XCTAssertEqual(tuning.highCutHz, 110)
        XCTAssertEqual(tuning.rmsWindowMs, 30)
    }
}
