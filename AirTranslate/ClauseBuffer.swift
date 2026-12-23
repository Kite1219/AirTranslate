import Foundation

/// Only newly committed words are spoken. Wait for agreement across actual
/// decoder results and keep the word at the right edge available for revision.
struct ClauseBuffer {
    let latency: Latency
    private var previous = [String]()
    private var committed = 0
    private var lastCut: Double = 0
    private var overlap = [String]()
    private static let boundaries: Set<String> = [
        "and", "but", "because", "then", "although", "while", "when", "so", "if",
        "và", "nhưng", "vì", "rồi", "nên", "khi", "nếu", "còn"
    ]

    init(latency: Latency) { self.latency = latency }

    mutating func observe(_ hypothesis: String, seconds: Double, final: Bool,
                          continuing: Bool = false) -> [String] {
        let words = hypothesis.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var result = [String]()
        let matches = zip(previous, words).prefix { pair in pair.0 == pair.1 }.count
        let end = final ? words.count : min(matches, max(0, words.count - 1))
        if !overlap.isEmpty && (end > 0 || final) {
            for n in (1...overlap.count).reversed() where n <= end {
                if overlap.suffix(n).elementsEqual(words.prefix(n)) { committed = n; break }
            }
            overlap = []
        }
        previous = words
        let cap = latency == .instant ? 6 : 10
        while end > committed {
            let upper = min(end, committed + cap)
            let boundary = (committed..<upper).last { index in
                guard index - committed >= 2 else { return false }
                if let mark = words[index].last, ".,?!;".contains(mark) { return true }
                return index + 1 < words.count && Self.boundaries.contains(words[index + 1])
            }
            let expired = seconds - lastCut >= (latency == .instant ? 2.1 : 3.5)
            let cut: Int
            if final && end - committed <= cap + 2 {
                cut = end
            } else if let boundary {
                cut = boundary + 1
            } else if end - committed >= cap || (expired && end - committed >= 3) {
                cut = upper
            } else { break }

            let clause = words[committed..<cut]
            // Silence/music gates are upstream. Reject degenerate decoder loops,
            // but preserve a real repeated word such as "no, no" or a number.
            if (clause.count < 5 || Set(clause).count > 1),
               clause.contains(where: { $0.contains(where: { $0.isLetter || $0.isNumber }) }) {
                result.append(clause.joined(separator: " "))
            }
            committed = cut
            lastCut = seconds
        }
        if final {
            overlap = continuing ? Array(words.suffix(3)) : []
            previous.removeAll()
            committed = 0
            lastCut = 0
        }
        return result
    }
}

enum PlaybackPace {
    static func next(current: Float, waiting: Int, buffered: Double, adaptive: Bool) -> Float {
        let target: Float
        if !adaptive { target = 1 }
        else if waiting > 2 || buffered > 4.5 { target = 1.25 }
        else if waiting >= 1 || buffered > 2.5 { target = 1.12 }
        else { target = 1 }
        return current + min(0.025, max(-0.025, target - current))
    }
}
