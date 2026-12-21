import Foundation

@main
struct DSPTestsRunner {
    static var failures: [String] = []

    static func check(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
        if !condition {
            let msg = "FAIL [\(URL(fileURLWithPath: file).lastPathComponent):\(line)]: \(message)"
            failures.append(msg)
            print(msg)
        }
    }

    static func measureSteadyStateSineGainDB(
        processor: inout BassDSPProcessor,
        frequency: Double,
        amplitude: Float = 0.1,
        sampleRate: Double = 48000.0
    ) -> Double {
        let totalSamples = 48000 // 1 second
        let settleSamples = 24000 // discard first 0.5 s transient
        var sumSqIn = 0.0
        var sumSqOut = 0.0
        var inPeak = 0.0
        var outPeak = 0.0
        var bassAccum = 0.0
        var minGain = 1.0

        for n in 0..<totalSamples {
            let x = amplitude * Float(sin(2.0 * Double.pi * frequency * Double(n) / sampleRate))
            let (yl, yr) = processor.processSample(
                left: x,
                right: x,
                inputPeakAccum: &inPeak,
                outputPeakAccum: &outPeak,
                bassEnergyAccum: &bassAccum,
                minGainApplied: &minGain
            )
            check(yl.isFinite && yr.isFinite, "Non-finite output sample at index \(n)")
            if n >= settleSamples {
                sumSqIn += Double(x * x)
                sumSqOut += Double(yl * yl)
            }
        }
        let rmsIn = sqrt(sumSqIn / Double(totalSamples - settleSamples))
        let rmsOut = sqrt(sumSqOut / Double(totalSamples - settleSamples))
        return 20.0 * log10(max(1e-12, rmsOut / max(1e-12, rmsIn)))
    }

    static func main() {
        let sr = 48000.0

        // 1. Flat unity gain check
        do {
            var proc = BassDSPProcessor(
                sampleRate: sr,
                parameters: DSPParameters(
                    isEnabled: true,
                    bassGainDB: 0.0,
                    bassFrequencyHz: 85.0,
                    subPunchDB: 0.0,
                    antiMudEnabled: false,
                    limiterEnabled: false,
                    preampDB: 0.0,
                    hpfFrequencyHz: 15.0
                )
            )
            let gain100 = measureSteadyStateSineGainDB(processor: &proc, frequency: 100.0)
            let gain1k = measureSteadyStateSineGainDB(processor: &proc, frequency: 1000.0)
            check(abs(gain100) < 0.15, "Flat 100 Hz gain expected ~0 dB, got \(gain100)")
            check(abs(gain1k) < 0.05, "Flat 1 kHz gain expected ~0 dB, got \(gain1k)")
            print("PASS: Flat unity test (100Hz=\(String(format: "%.3f", gain100)) dB, 1kHz=\(String(format: "%.3f", gain1k)) dB)")
        }

        // 2. Low-shelf +10 dB boost at 50 Hz vs 4 kHz passthrough
        do {
            var proc = BassDSPProcessor(
                sampleRate: sr,
                parameters: DSPParameters(
                    isEnabled: true,
                    bassGainDB: 10.0,
                    bassFrequencyHz: 100.0,
                    subPunchDB: 0.0,
                    antiMudEnabled: false,
                    limiterEnabled: false,
                    preampDB: 0.0,
                    hpfFrequencyHz: 15.0
                )
            )
            let gain45 = measureSteadyStateSineGainDB(processor: &proc, frequency: 45.0, amplitude: 0.05)
            let gain4k = measureSteadyStateSineGainDB(processor: &proc, frequency: 4000.0, amplitude: 0.05)
            check(gain45 > 8.0 && gain45 < 11.0, "Low-shelf +10 dB at 45 Hz out of range: \(gain45)")
            check(abs(gain4k) < 0.15, "High freq 4 kHz should remain near 0 dB, got \(gain4k)")
            print("PASS: Low-shelf +10 dB test (45Hz=\(String(format: "%.2f", gain45)) dB, 4kHz=\(String(format: "%.2f", gain4k)) dB)")
        }

        // 3. Sub-bass punch (+6 dB at 55 Hz)
        do {
            var proc = BassDSPProcessor(
                sampleRate: sr,
                parameters: DSPParameters(
                    isEnabled: true,
                    bassGainDB: 0.0,
                    bassFrequencyHz: 85.0,
                    subPunchDB: 6.0,
                    antiMudEnabled: false,
                    limiterEnabled: false,
                    preampDB: 0.0,
                    hpfFrequencyHz: 15.0
                )
            )
            let gain55 = measureSteadyStateSineGainDB(processor: &proc, frequency: 55.0, amplitude: 0.05)
            let gain1k = measureSteadyStateSineGainDB(processor: &proc, frequency: 1000.0, amplitude: 0.05)
            check(abs(gain55 - 6.0) < 0.5, "Sub-punch at 55 Hz expected ~6 dB, got \(gain55)")
            check(abs(gain1k) < 0.1, "Sub-punch at 1 kHz should be ~0 dB, got \(gain1k)")
            print("PASS: Sub-punch test (55Hz=\(String(format: "%.2f", gain55)) dB)")
        }

        // 4. Sub-sonic HPF attenuation at 12 Hz when set to 55 Hz
        do {
            var proc = BassDSPProcessor(
                sampleRate: sr,
                parameters: DSPParameters(
                    isEnabled: true,
                    bassGainDB: 0.0,
                    bassFrequencyHz: 85.0,
                    subPunchDB: 0.0,
                    antiMudEnabled: false,
                    limiterEnabled: false,
                    preampDB: 0.0,
                    hpfFrequencyHz: 55.0
                )
            )
            let gain12 = measureSteadyStateSineGainDB(processor: &proc, frequency: 12.0, amplitude: 0.2)
            check(gain12 < -20.0, "HPF 55 Hz should attenuate 12 Hz by >20 dB, got \(gain12)")
            print("PASS: Sub-sonic HPF test (12Hz=\(String(format: "%.2f", gain12)) dB)")
        }

        // 5. Anti-mud dip at 260 Hz (-2.5 dB)
        do {
            var proc = BassDSPProcessor(
                sampleRate: sr,
                parameters: DSPParameters(
                    isEnabled: true,
                    bassGainDB: 0.0,
                    bassFrequencyHz: 85.0,
                    subPunchDB: 0.0,
                    antiMudEnabled: true,
                    limiterEnabled: false,
                    preampDB: 0.0,
                    hpfFrequencyHz: 15.0
                )
            )
            let gain260 = measureSteadyStateSineGainDB(processor: &proc, frequency: 260.0, amplitude: 0.1)
            check(abs(gain260 - (-2.5)) < 0.3, "Anti-mud at 260 Hz expected ~-2.5 dB, got \(gain260)")
            print("PASS: Anti-mud test (260Hz=\(String(format: "%.2f", gain260)) dB)")
        }

        // 6. Extreme limiter safety test: 0 dBFS 60 Hz sine + 15 dB boost + 8 dB sub-punch
        do {
            var proc = BassDSPProcessor(
                sampleRate: sr,
                parameters: DSPParameters(
                    isEnabled: true,
                    bassGainDB: 15.0,
                    bassFrequencyHz: 90.0,
                    subPunchDB: 8.0,
                    antiMudEnabled: false,
                    limiterEnabled: true,
                    preampDB: 0.0,
                    hpfFrequencyHz: 25.0
                )
            )
            var inPeak = 0.0
            var outPeak = 0.0
            var bassAccum = 0.0
            var minGain = 1.0
            var maxAbsOut: Float = 0.0

            for n in 0..<48000 {
                let x = Float(sin(2.0 * Double.pi * 60.0 * Double(n) / sr))
                let (yl, yr) = proc.processSample(
                    left: x,
                    right: -x,
                    inputPeakAccum: &inPeak,
                    outputPeakAccum: &outPeak,
                    bassEnergyAccum: &bassAccum,
                    minGainApplied: &minGain
                )
                check(yl.isFinite && yr.isFinite, "Limiter produced non-finite sample")
                maxAbsOut = max(maxAbsOut, max(abs(yl), abs(yr)))
            }
            check(maxAbsOut <= 1.0, "Limiter exceeded 1.0 ceiling: \(maxAbsOut)")
            check(minGain < 0.5, "Limiter should engage under +23 dB boost, minGain=\(minGain)")
            print("PASS: Limiter ceiling test (maxPeak=\(String(format: "%.4f", maxAbsOut)), minGain=\(String(format: "%.3f", minGain)))")
        }

        // 7. Bypass bit-exact test
        do {
            var params = BassPreset.extreme.parameters
            params.isEnabled = false
            var proc = BassDSPProcessor(sampleRate: sr, parameters: params)
            let count = 256
            let inL = (0..<count).map { Float(sin(Double($0) * 0.13)) }
            let inR = (0..<count).map { Float(cos(Double($0) * 0.07)) }
            var outL = [Float](repeating: 0, count: count)
            var outR = [Float](repeating: 0, count: count)

            let meters = inL.withUnsafeBufferPointer { lPtr in
                inR.withUnsafeBufferPointer { rPtr in
                    outL.withUnsafeMutableBufferPointer { olPtr in
                        outR.withUnsafeMutableBufferPointer { orPtr in
                            proc.processBuffer(
                                leftIn: lPtr.baseAddress!,
                                rightIn: rPtr.baseAddress!,
                                leftOut: olPtr.baseAddress!,
                                rightOut: orPtr.baseAddress!,
                                frameCount: count
                            )
                        }
                    }
                }
            }
            check(outL == inL && outR == inR, "Bypass output did not match input bit-for-bit")
            check(meters.isReceivingAudio, "Bypass should still report receiving audio")
            print("PASS: Bypass bit-exactness test")
        }

        // 8. Analytical totalMagnitudeDB vs measured steady-state RMS
        do {
            let params = BassPreset.club.parameters
            let testFreqs: [Double] = [40, 60, 100, 260, 1000, 5000]
            for f in testFreqs {
                var proc = BassDSPProcessor(
                    sampleRate: sr,
                    parameters: DSPParameters(
                        isEnabled: params.isEnabled,
                        bassGainDB: params.bassGainDB,
                        bassFrequencyHz: params.bassFrequencyHz,
                        subPunchDB: params.subPunchDB,
                        antiMudEnabled: params.antiMudEnabled,
                        limiterEnabled: false,
                        preampDB: params.preampDB,
                        hpfFrequencyHz: params.hpfFrequencyHz
                    )
                )
                let measured = measureSteadyStateSineGainDB(processor: &proc, frequency: f, amplitude: 0.02)
                let analytical = BassDSPProcessor.totalMagnitudeDB(
                    atFrequency: f,
                    sampleRate: sr,
                    parameters: params
                )
                check(
                    abs(measured - analytical) < 0.35,
                    "Curve mismatch at \(f) Hz: measured=\(measured) dB vs analytical=\(analytical) dB"
                )
            }
            print("PASS: Analytical EQ curve matches measured DSP response within ±0.35 dB")
        }

        // 9. Smooth fade-out and fade-in mute envelope test
        do {
            var proc = BassDSPProcessor(sampleRate: sr, parameters: BassPreset.deepBass.parameters)
            var inPeak = 0.0
            var outPeak = 0.0
            var bassAccum = 0.0
            var minGain = 1.0

            // Warm up steady signal
            for n in 0..<2400 {
                let x = 0.5 * Float(sin(2.0 * Double.pi * 80.0 * Double(n) / sr))
                _ = proc.processSample(
                    left: x,
                    right: x,
                    inputPeakAccum: &inPeak,
                    outputPeakAccum: &outPeak,
                    bassEnergyAccum: &bassAccum,
                    minGainApplied: &minGain
                )
            }

            // Trigger smooth mute-out (~15 ms = 720 samples at 48 kHz)
            proc.setOutputMuted(true)
            var tailPeak: Float = 0.0
            for n in 2400..<3600 {
                let x = 0.5 * Float(sin(2.0 * Double.pi * 80.0 * Double(n) / sr))
                let (yl, yr) = proc.processSample(
                    left: x,
                    right: x,
                    inputPeakAccum: &inPeak,
                    outputPeakAccum: &outPeak,
                    bassEnergyAccum: &bassAccum,
                    minGainApplied: &minGain
                )
                check(yl.isFinite && yr.isFinite, "Mute-out produced non-finite sample")
                if n >= 3200 {
                    tailPeak = max(tailPeak, max(abs(yl), abs(yr)))
                }
            }
            check(tailPeak < 1e-6, "Expected silence after mute fade-out, got tailPeak=\(tailPeak)")

            // Fade back in and verify signal recovers
            proc.setOutputMuted(false)
            var recoveredPeak: Float = 0.0
            for n in 3600..<4800 {
                let x = 0.5 * Float(sin(2.0 * Double.pi * 80.0 * Double(n) / sr))
                let (yl, yr) = proc.processSample(
                    left: x,
                    right: x,
                    inputPeakAccum: &inPeak,
                    outputPeakAccum: &outPeak,
                    bassEnergyAccum: &bassAccum,
                    minGainApplied: &minGain
                )
                check(yl.isFinite && yr.isFinite, "Fade-in produced non-finite sample")
                if n >= 4400 {
                    recoveredPeak = max(recoveredPeak, max(abs(yl), abs(yr)))
                }
            }
            check(recoveredPeak > 0.3, "Expected recovered audio after fade-in, got \(recoveredPeak)")
            print("PASS: Smooth mute fade-out/fade-in test (tail=\(tailPeak), recovered=\(String(format: "%.3f", recoveredPeak)))")
        }

        // 10. Lookahead limiter clean bass waveform test (no square-wave clipping)
        do {
            var proc = BassDSPProcessor(
                sampleRate: sr,
                parameters: DSPParameters(
                    isEnabled: true,
                    bassGainDB: 12.0,
                    bassFrequencyHz: 90.0,
                    subPunchDB: 0.0,
                    antiMudEnabled: false,
                    limiterEnabled: true,
                    preampDB: 0.0,
                    hpfFrequencyHz: 25.0
                )
            )
            var inPeak = 0.0
            var outPeak = 0.0
            var bassAccum = 0.0
            var minGain = 1.0
            var steadyMaxPeak: Double = 0.0
            var steadySumSq: Double = 0.0
            let totalSamples = 48000
            let settleSamples = 24000

            for n in 0..<totalSamples {
                let x = Float(sin(2.0 * Double.pi * 55.0 * Double(n) / sr))
                let (yl, yr) = proc.processSample(
                    left: x,
                    right: x,
                    inputPeakAccum: &inPeak,
                    outputPeakAccum: &outPeak,
                    bassEnergyAccum: &bassAccum,
                    minGainApplied: &minGain
                )
                check(yl.isFinite && yr.isFinite, "Lookahead limiter produced non-finite sample")
                if n >= settleSamples {
                    let s = Double(yl)
                    steadyMaxPeak = max(steadyMaxPeak, abs(s))
                    steadySumSq += s * s
                }
            }
            let rms = sqrt(steadySumSq / Double(totalSamples - settleSamples))
            let crestFactor = steadyMaxPeak / max(1e-12, rms)
            check(steadyMaxPeak <= 0.96, "Lookahead limiter steady peak exceeded 0.96: \(steadyMaxPeak)")
            check(
                crestFactor >= 1.30 && crestFactor <= 1.50,
                "Expected clean sine crest factor ~1.414 (not clipped square wave), got \(crestFactor)"
            )
            print("PASS: Lookahead limiter clean bass waveform test (peak=\(String(format: "%.4f", steadyMaxPeak)), crest=\(String(format: "%.3f", crestFactor)), minGain=\(String(format: "%.3f", minGain)))")
        }

        if failures.isEmpty {
            print("\nALL DSP TESTS PASSED!")
        } else {
            print("\n\(failures.count) TEST(S) FAILED")
            exit(1)
        }
    }
}
