import Foundation

/// Removes pure hesitation sounds ("um", "uh", "er", "hmm", "ừm", "ờm") right after ASR.
/// Intentionally keeps meaningful words like "oh", "like", "well", "so", "right",
/// "actually", "uh-huh", standalone Vietnamese "ừ", and sentence-final "à".
enum FillerFilter {
    private static let englishFillers: Set<String> = [
        "um", "umm", "ummm", "uh", "uhh", "uhhh", "uhm",
        "er", "err", "erm", "ah", "ahh", "hmm", "hm", "hmmm", "mhm", "eh"
    ]

    private static let vietnameseFillers: Set<String> = [
        "ừm", "ừmm", "ờm", "ờmm", "ờ", "ờờ", "ừ", "ưm", "àờ", "ơ",
        "hmm", "hm", "um", "uh"
    ]

    private static let edgePunct = CharacterSet(charactersIn: ".,?!;:…\"'“”()[]—-")
    private static let clausePunct = Set<Character>(".?!;")
    private static let anyPunct = Set<Character>(".?!;,:")

    static func strip(_ text: String, language: Language) -> String {
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return "" }
        let fillers = language == .english ? englishFillers : vietnameseFillers
        var kept = [String]()
        kept.reserveCapacity(tokens.count)

        for token in tokens {
            let clean = token.lowercased().precomposedStringWithCanonicalMapping
                .trimmingCharacters(in: edgePunct)
            // Standalone Vietnamese "ừ" can mean "yeah / okay".
            if language == .vietnamese && clean == "ừ" && tokens.count == 1 {
                kept.append(token)
                continue
            }
            if fillers.contains(clean) {
                if let last = token.last, clausePunct.contains(last),
                   let prev = kept.last, let prevLast = prev.last, !anyPunct.contains(prevLast) {
                    kept[kept.count - 1] = prev + String(last)
                }
                continue
            }
            kept.append(token)
        }

        var result = kept.joined(separator: " ")
        for p in [",", ".", "?", "!", ";", ":"] {
            result = result.replacingOccurrences(of: " " + p, with: p)
        }
        while let first = result.first, ",.;:—- ".contains(first) {
            result.removeFirst()
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
