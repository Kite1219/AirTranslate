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

extension Speed {
    // Set once on the playback graph. Both synthesizers use the same clock.
    var playbackRate: Float {
        switch self {
        case .slow: return 0.82
        case .normal: return 1
        case .fast: return 1.22
        }
    }
}

/// Capture and captions must stay alive even when a slow voice cannot keep up.
/// Keep complete clauses in order. Never interrupt a phrase that's playing.
struct LiveClauses {
    struct Entry {
        var text: String
        let time: ContinuousClock.Instant
    }
    private var items: [Entry] = []
    var count: Int { items.count }
    var isEmpty: Bool { items.isEmpty }

    /// On sustained overload favor live speech over indefinitely delayed speech.
    /// The caller displays a notice whenever an older clause is retired.
    mutating func append(_ entry: Entry, now: ContinuousClock.Instant = .now) -> Bool {
        items.append(entry)
        var skipped = false
        while items.count > 1 && (items.count > 12 ||
             items[0].time.duration(to: now) > .seconds(10) ||
             items.reduce(0, { $0 + $1.text.utf8.count }) > 2048) {
            items.removeFirst()
            skipped = true
        }
        return skipped
    }

    mutating func take(combine: Bool) -> Entry {
        var first = items.removeFirst()
        if combine, let next = items.first, first.text.count + next.text.count < 90 {
            first.text += " " + items.removeFirst().text
        }
        return first
    }
}

/// Hysteresis prevents oscillation. Only consider actual *waiting* phrases at
/// the onset of the next utterance. Never modulate the current phrase.
struct CatchUp {
    private var active = false
    mutating func multiplier(waiting: Int, enabled: Bool) -> Float {
        if !enabled || waiting <= 1 { active = false }
        else if waiting >= 4 { active = true }
        return active ? 1.06 : 1
    }
}

struct ThermalRecovery {
    private(set) var reduced = false
    private var coolTicks = 0
    mutating func observe(_ state: ProcessInfo.ThermalState) throws {
        switch state {
        case .critical: throw StreamFailure.hot
        case .serious:
            coolTicks = 0
            reduced = true
        default:
            guard reduced else { return }
            coolTicks += 1
            if coolTicks >= 12 { reduced = false }
        }
    }
}
