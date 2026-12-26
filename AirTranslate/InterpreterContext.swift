import Foundation

enum VietnameseSpeaker: String, CaseIterable {
    case automatic, compact, yenNhi, ngocLan, minhAnh, quangHuy, thuHa
    var id: Int32? {
        switch self {
        case .automatic, .compact: return nil
        case .ngocLan: return 0
        case .minhAnh: return 1
        case .quangHuy: return 2
        case .thuHa: return 3
        case .yenNhi: return 4
        }
    }
}

enum Listener: String, CaseIterable {
    case automatic, bac = "bác", co = "cô", chu = "chú", ong = "ông", ba = "bà"
}

enum EnglishEngine: String {
    case automatic, apple, standard
    enum Source { case large, apple, compact }

    func select(pacing: Latency, largeInstalled: Bool, appleInstalled: Bool) -> Source {
        switch self {
        case .standard: return .compact
        case .apple: return .apple
        case .automatic:
            if pacing == .instant { return .compact }
            if largeInstalled { return .large }
            if appleInstalled { return .apple }
            return .compact
        }
    }
}

struct EnglishSettings {
    var voice: VietnameseSpeaker = .automatic
    var useEnglishVoice = true
    var listener: Listener = .automatic
    var focus = true
    var removeFillers = true
    var engine: EnglishEngine = .automatic
    var phrases = ""

    var hints: [String] {
        let custom = phrases.split(separator: ",").prefix(15).map {
            String($0.prefix(45)).trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        return custom + ["appointment", "prescription", "pharmacy", "refill", "blood pressure",
                         "insurance card", "co-pay", "date of birth", "checking account", "routing number",
                         "debit card", "boarding pass", "gate number", "driver's license", "zip code",
                         "customer service", "receipt", "cash back", "Social Security", "immigration",
                         "manicure", "pedicure", "gel polish", "acrylic nails", "cuticles",
                         "French tips", "dip powder", "almond shaped", "nail salon", "top coat"]
    }

    /// The installed FastConformer vocabulary includes word-start pieces.
    /// Keep the hints in memory and send only tokens in this exact model.
    func tokenHints(vocabulary: Set<String>) -> String {
        var phrases = Set<String>()
        for term in hints {
            let normalized = term.lowercased().split(whereSeparator: \.isWhitespace)
            var rest = "▁" + normalized.joined(separator: "▁")
            var pieces = [String]()
            while !rest.isEmpty {
                var size = min(rest.count, 24)
                while size > 0 && !vocabulary.contains(String(rest.prefix(size))) { size -= 1 }
                if size == 0 { break }
                pieces.append(String(rest.prefix(size)))
                rest.removeFirst(size)
            }
            if rest.isEmpty && !pieces.isEmpty { phrases.insert(pieces.joined(separator: " ")) }
        }
        return phrases.sorted().joined(separator: "\n")
    }
}

/// Keep words that change the interpretation of a quantity or an unfinished
/// thought together. The hard deadline still guarantees progress on a monologue.
enum EnglishBoundary {
    private static let unfinished: Set<String> = [
        "a","an","the","this","these","those","your","our","my","his","her","their",
        "is","are","am","was","were","has","have","had","do","does","did","would","could",
        "should","will","can","can't","cannot","not","don't","doesn't","didn't","won't","no",
        "very","please","just","only","to","of","for","at","on","in","about","from","with",
        "until","between","and","or","if","before","after","because","that","but","than",
        "i","you","she","he","we","they","it","how","when","what","where","why"
    ]
    private static let counts: Set<String> = [
        "zero","one","two","three","four","five","six","seven","eight","nine","ten","eleven",
        "twelve","thirteen","fourteen","fifteen","sixteen","seventeen","eighteen","nineteen",
        "twenty","thirty","forty","fifty","sixty","seventy","eighty","ninety","hundred",
        "thousand","million","half","quarter","point"
    ]
    private static let pairs: Set<String> = [
        "blood pressure","insurance card","credit card","debit card","checking account","savings account",
        "social security","security number","date of","zip code","boarding pass","gate number",
        "driver's license","cash back","phone number","first name","last name","pick up","check in",
        "gel polish","dip powder","acrylic nails","french tips","full set","nail polish","top coat",
        "base coat","almond shaped","nail salon","a little","little shorter","little longer","next week","next month","next year","left turn","right turn","turn left","turn right"
    ]

    static func safe(_ words: [String], cut: Int) -> Bool {
        let last = words[cut - 1].lowercased().replacingOccurrences(of: "’", with: "'")
        if last.last.map({ "?!,;".contains($0) }) == true { return true }
        if unfinished.contains(last) { return false }
        guard cut < words.count else { return true }
        let next = words[cut].lowercased().trimmingCharacters(in: .punctuationCharacters)
        if ["more","less","later","earlier","higher","lower"].contains(last), next == "than" { return false }
        if ["first","second","third","last","next","this"].contains(last),
           ["monday","tuesday","wednesday","thursday","friday","saturday","sunday","morning","weekend"].contains(next) { return false }
        if cut >= 2, ["not","don't","can't","cannot","never","won't"].contains(
            words[cut - 2].lowercased().replacingOccurrences(of: "’", with: "'")
        ) { return false }
        if pairs.contains(last + " " + next) { return false }
        if last.contains(where: \.isNumber) || counts.contains(last) {
            if counts.contains(next) || next.contains(where: \.isNumber) ||
               ["am","pm","a.m","p.m","dollars","cents","percent","mg","milligrams","tablets","minutes","hours","days","years","o'clock","miles","pounds","weeks","months","bucks","degrees"].contains(next) {
                return false
            }
        }
        return true
    }
}

struct RecognitionUpdate {
    var clauses: [String] = []
    var following = ""
}

/// Apple translates one string at a time. Re-translate a bounded context
/// window and emit only a verifiably isolated new span. No input is persisted.
struct InterpreterContext {
    private var history = ""
    private var lastTime: ContinuousClock.Instant?
    private var misses = 0
    private var cooldown = 0

    static func prepare(_ text: String) -> String {
        var value = text
        let lower = text.lowercased()
        // Correct a measured recognition error only in clear nail-care context.
        if lower.contains("manicure") || lower.contains("nail salon") || lower.contains("gel polish") {
            value = value.replacingOccurrences(of: "\\bpenni\\s?cure\\b", with: "pedicure",
                                                options: [.regularExpression, .caseInsensitive])
        }
        return value.replacingOccurrences(of: "\\bi\\b", with: "I", options: .regularExpression)
    }

    static func breathGroups(_ text: String) -> [String] {
        let words = text.split(whereSeparator: \.isWhitespace)
        var start = 0
        var groups = [String]()
        for i in words.indices {
            guard i - start >= 4, words.count - i > 3, let c = words[i].last else { continue }
            if ".?!;".contains(c) || (i - start >= 8 && ",:".contains(c)) {
                groups.append(words[start...i].joined(separator: " "))
                start = i + 1
            }
        }
        if start < words.count { groups.append(words[start...].joined(separator: " ")) }
        return groups
    }

    mutating func request(source: String, following: String, time: ContinuousClock.Instant,
                          useContext: Bool) -> String? {
        if let lastTime, lastTime.duration(to: time) > .seconds(9) { history = "" }
        let before = history
        lastTime = time
        history = (history + " " + source).split(separator: " ").suffix(22).joined(separator: " ")
        if cooldown > 0 { cooldown -= 1; return nil }
        guard useContext, !before.isEmpty || !following.isEmpty else { return nil }
        let after = following.split(separator: " ").prefix(5).joined(separator: " ")
        guard !(before + source + after).contains(where: { $0 == "⟦" || $0 == "⟧" }) else { return nil }
        return [before, "⟦\(source)⟧", after].filter { !$0.isEmpty }.joined(separator: " ")
    }

    mutating func extract(_ result: String, for source: String) -> String? {
        let parts = result.components(separatedBy: "⟦")
        if parts.count == 2, !parts[0].contains("⟧") {
            let tail = parts[1].components(separatedBy: "⟧")
            let value = tail[0].trimmingCharacters(in: .whitespacesAndNewlines)
            if tail.count == 2, value.contains(where: { $0.isLetter || $0.isNumber }),
               value.count <= max(32, source.count * 4),
               source.filter(\.isNumber) == value.filter(\.isNumber) {
                misses = 0
                return value
            }
        }
        misses += 1
        if misses >= 2 { cooldown = 12; misses = 0 }
        return nil
    }

    /// Limit changes to a clear form of direct address. Never change a
    /// mention of a friend, a plural, a quote, or an inferred relationship.
    static func address(_ text: String, source: String, listener: Listener) -> String {
        guard listener != .automatic, !source.contains("\""), !source.contains("“") else { return text }
        let en = source.lowercased()
        guard ["you ", "your ", "can you ", "could you ", "would you ", "do you ", "are you ",
               "please ", "thank you", "did you ", "have you "].contains(where: { en.hasPrefix($0) }),
              !["you all", "you guys", "your friend", "you both"].contains(where: { en.contains($0) })
        else { return text }
        let lower = text.lowercased()
        for prefix in ["bạn ", "xin bạn ", "mời bạn ", "cảm ơn bạn", "của bạn ", "xin chào bạn"] where lower.hasPrefix(prefix) {
            guard let range = text.range(of: "bạn", options: .caseInsensitive) else { return text }
            let rest = text[range.upperBound...].lowercased()
            if rest.hasPrefix(" bè") || rest.hasPrefix(" thân") || rest.hasPrefix(" học") { return text }
            let word = text[range].first?.isUppercase == true ? listener.rawValue.capitalized : listener.rawValue
            return text.replacingCharacters(in: range, with: word)
        }
        return text
    }

    static func spoken(_ text: String) -> String {
        // Keep captions literal. Only expand unambiguous abbreviations in audio.
        var value = text
        for (unit, full) in [("kg", "ki lô gam"), ("km", "ki lô mét"), ("cm", "xăng ti mét"),
                             ("mg", "mi li gam"), ("ml", "mi li lít"), ("USD", "đô la Mỹ")] {
            value = value.replacingOccurrences(of: "(?<=\\d)\\s*" + unit + "\\b",
                                                with: " " + full, options: .regularExpression)
        }
        return value
    }
}

/// Prepare enough audio to hide the next synthesis delay. Never wait to
/// fill this reserve before playing the first phrase.
struct PlaybackReserve {
    private(set) var seconds = 1.1
    mutating func observe(_ delay: Double) {
        let target = max(0.65, min(2.6, 0.35 + delay * 1.5))
        seconds += (target - seconds) * (target > seconds ? 0.75 : 0.15)
    }
}
