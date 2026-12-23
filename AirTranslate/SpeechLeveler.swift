import Foundation

/// English, 16 kHz, 32 ms blocks. Remove rumble, raise quiet syllables
/// smoothly, and cap gain by both the estimated noise floor and sample peak.
/// No distance assumption or hardware gain adjustment is needed.
struct SpeechLeveler {
    private var dc: Float = 0
    private var secondDC: Float = 0
    private var floor: Float = 0.001
    private var envelope: Float = 0
    private var gain: Float = 1

    mutating func process(_ input: [Float], speechActive: Bool, wind: Bool = false) -> [Float] {
        guard !input.isEmpty else { return [] }
        var out = input
        var power: Float = 0
        var peak: Float = 0
        for i in out.indices {
            var x = out[i] - dc
            dc += (wind ? 0.033 : 0.018) * x
            if wind {
                x -= secondDC
                secondDC += 0.033 * x
            }
            power += x * x
            peak = max(peak, abs(x))
            out[i] = x
        }
        let rms = (power / Float(out.count)).squareRoot()
        envelope = max(rms, envelope * 0.96)
        if !speechActive { floor += (rms - floor) * (rms < floor ? 0.18 : 0.006) }
        let ceiling = 0.88 / max(peak, 0.0001)
        let noise = max(floor, 0.0001)
        var target = max(1, min(12, 0.048 / max(envelope, 0.0001), 0.012 / noise))
        if !speechActive && rms < floor * 1.25 {
            target = max(1, min(gain, 0.003 / noise))
        }
        let start = min(gain, ceiling)
        gain = min(ceiling, gain + (target - gain) * (target > gain ? 0.22 : 0.33))
        let step = (gain - start) / Float(max(1, out.count - 1))
        for i in out.indices { out[i] *= start + step * Float(i) }
        return out
    }
}
