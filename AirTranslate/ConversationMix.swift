/// A brief overlap often means that another person is starting a turn.
/// Require independent evidence in two consecutive windows.
struct OverlapConfirmation {
    private var previous = false

    mutating func observe(_ current: Bool) -> Bool {
        defer { previous = current }
        return previous && current
    }
}

/// A temporary emphasis, never a hard mute. Preserve quiet syllables whenever
/// the extractor loses energy, and fade back to ordinary speech at both ends.
enum ConversationMix {
    static func render(_ speech: [Float], _ isolated: [Float]) -> [Float] {
        precondition(speech.count == isolated.count && speech.count == 16384)
        var result = speech
        for start in stride(from: 0, to: speech.count, by: 2048) {
            let range = start..<(start + 2048)
            let dry = speech[range].reduce(Float.zero) { $0 + $1 * $1 }
            let wet = isolated[range].reduce(Float.zero) { $0 + $1 * $1 }
            let ratio = wet.squareRoot() / (dry.squareRoot() + 0.0000001)
            let weight = Float(0.8) * min(1, max(0, (ratio - 0.08) * 5))
            for i in range {
                let edge = min(i, speech.count - 1 - i)
                let gain = weight * min(1, Float(edge) / 160)
                result[i] += gain * (isolated[i] - speech[i])
            }
        }
        return result
    }
}
