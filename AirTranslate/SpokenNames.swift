import Foundation

/// Keep the actual caption separate from the text supplied to each voice.
struct SpeechPart: Equatable {
    var text: String
    let english: Bool
}

/// Join mixed speech in the existing 24 kHz mono graph. Process only
/// boundaries between voices. Never apply this to ordinary Vietnamese.
struct VoiceJoin {
    private(set) var samples = [Float]()
    private var nextPause = 0
    private var level: Float?

    mutating func append(_ block: [Float], part: SpeechPart) -> Bool {
        guard let first = block.firstIndex(where: { abs($0) > 0.002 }),
              let last = block.lastIndex(where: { abs($0) > 0.002 }) else { return false }
        let lo = max(0, first - 432)
        let hi = min(block.count, last + 481)
        let count = hi - lo
        guard count > 0, samples.count + nextPause + count <= 30 * 24000 else { return false }
        var energy = Float.zero
        var peak = Float.zero
        for sample in block[lo..<hi] {
            guard sample.isFinite else { return false }
            energy += sample * sample
            peak = max(peak, abs(sample))
        }
        let rms = (energy / Float(count)).squareRoot()
        if !part.english { level = rms }
        let gain = part.english ? min(0.96 / peak, max(0.5, min(1.35, (level ?? 0.085) / rms))) : 1
        samples.append(contentsOf: repeatElement(0, count: nextPause))
        let fade = min(144, count / 2)
        for i in 0..<count {
            let edge = min(i, count - 1 - i)
            let envelope: Float = edge < fade ? Float(edge) / Float(fade) : 1
            samples.append(block[lo + i] * gain * envelope)
        }
        let mark = part.text.last ?? " "
        nextPause = ".?!".contains(mark) ? 3960 : (",;:".contains(mark) ? 2160 : 360)
        return true
    }
}

/// An English token must have occurred in this same source clause. Never
/// switch languages based only on missing Vietnamese tone marks.
struct SpokenNames {
    private static let brands: [String: String] = {
        let list = """
        Starbucks Venmo Zelle PayPal Costco Walmart Walgreens DoorDash Grubhub
        Netflix Spotify Uber Lyft Instacart Sephora Ulta Microsoft Facebook
        Instagram WhatsApp YouTube TikTok ChatGPT Google Gmail Bluetooth
        Samsung iPhone iPad iCloud iMessage MacBook AirPods AirDrop AirTag
        Amazon Airbnb FedEx Safeway Xfinity LinkedIn Snapchat WeChat
        """
        return Dictionary(uniqueKeysWithValues: list.split(whereSeparator: \.isWhitespace).map {
            ($0.lowercased(), String($0))
        })
    }()
    private static let initials: Set<String> = [
        "UPS","USPS","CVS","ATM","PIN","GPS","USB","ID","QR","DMV","HMO","PPO",
        "MRI","ER","ICU","FBI","BBC","CNN","CEO","TV","DVD","BMW","KFC","PDF",
        "SMS","VIP","USA","FAQ","ETA","HIV","HTML","HDMI","AI","PC","AA","AAA"
    ]
    private static let ordinary: Set<String> = [
        "i","we","you","he","she","they","it","your","my","the","in","yes","no","can",
        "do","hello","hi","wait","thanks","thank","please","okay","what","why","who",
        "when","where","how","that","is","this","of","on","to","at","for","and","or",
        "open","close","come","stop","go","good","sorry","morning","help","now","here"
    ]
    private static let words = try! NSRegularExpression(pattern: #"[\p{L}\p{M}]+[\p{L}\p{M}\p{N}]*"#)
    private static func ranges(in text: String) -> [Range<String.Index>] {
        words.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text)
        }
    }

    private let source: String
    private let tokens: [Range<String.Index>]
    private let spellings: Set<String>
    private let fixed: [String: String]
    private let sourceNames: [Range<String.Index>: String]

    init(source: String) {
        self.source = source
        let ranges = Self.ranges(in: source)
        tokens = ranges
        let words = ranges.map { String(source[$0]) }
        let lower = words.map { $0.lowercased() }
        var required: [Range<String.Index>: String] = [:]
        for (index, word) in words.enumerated() {
            let key = lower[index]
            if let brand = Self.brands[key] {
                required[ranges[index]] = brand
            } else if Self.initials.contains(word) {
                required[ranges[index]] = word
            }
            let next = index + 1 < lower.count ? lower[index + 1] : ""
            if ((key == "apple" && ["pay","watch","music","store"].contains(next))
                || (key == "google" && ["pay","maps","drive","play"].contains(next))
                || (key == "cash" && next == "app")),
               source[ranges[index].upperBound..<ranges[index+1].lowerBound].allSatisfy(\.isWhitespace) {
                required[ranges[index]] = key.capitalized
                required[ranges[index + 1]] = next.capitalized
            }
            if ["pro","max","plus","mini"].contains(key), index > 0,
               required[ranges[index - 1]] != nil,
               ["iphone","ipad","macbook","airpods","pro"].contains(lower[index - 1]) {
                required[ranges[index]] = key.capitalized
            }
        }
        spellings = Set(lower)
        sourceNames = required
        var canonical: [String: String] = [:]
        for name in required.values { canonical[name.lowercased()] = name }
        fixed = canonical
    }

    // “Ai” (who) and “pin” (battery) can coexist with English AI and PIN.
    private func protected(_ word: Substring) -> String? {
        guard let name = fixed[word.lowercased()] else { return nil }
        if Self.initials.contains(name), word != name { return nil }
        return name
    }

    /// A bare brand such as “Venmo?” is already a complete answer.
    var literal: String? {
        guard !tokens.isEmpty, tokens.count <= 6,
              tokens.count == sourceNames.count else { return nil }
        return caption(source)
    }

    func caption(_ text: String) -> String {
        guard !fixed.isEmpty else { return text }
        var result = ""
        var cursor = text.startIndex
        for range in Self.ranges(in: text) {
            result += text[cursor..<range.lowerBound]
            result += protected(text[range]) ?? String(text[range])
            cursor = range.upperBound
        }
        result += text[cursor...]
        return result
    }

    /// Retry only a missing protected name. Never put markers in the ordinary
    /// translation, caption, history or spoken output.
    struct Retry {
        let input: String
        let names: [(String, String)]
        let digits: String
        func restore(_ output: String) -> String? {
            var value = output
            var outside = output
            for (tag, name) in names {
                let fields = value.components(separatedBy: tag)
                guard fields.count == 2 else { return nil }
                value = fields.joined(separator: name)
                outside = outside.replacingOccurrences(of: tag, with: " ")
            }
            guard outside.contains(where: \.isLetter),
                  !value.uppercased().contains("ZQX"),
                  value.filter(\.isNumber) == digits,
                  value.count <= max(50, 4 * input.count),
                  output.filter(\.isLetter).lowercased() != input.filter(\.isLetter).lowercased()
            else { return nil }
            return value
        }
    }

    func retryIfMissing(in translation: String) -> Retry? {
        guard !fixed.isEmpty, !source.uppercased().contains("ZQX") else { return nil }
        let found = Self.ranges(in: translation).compactMap { protected(translation[$0]) }
        var names: [(String, String)] = []
        var input = ""
        var cursor = source.startIndex
        for range in tokens {
            guard let name = sourceNames[range] else { continue }
            let gap = String(source[cursor..<range.lowerBound])
            if !names.isEmpty, gap.allSatisfy(\.isWhitespace) {
                names[names.count - 1].1 += " " + name
                cursor = range.upperBound
                continue
            }
            guard names.count < 6 else { return nil }
            let tag = "ZQX" + String("ABCDEF".dropFirst(names.count).prefix(1)) + "XZ"
            input += gap + tag
            cursor = range.upperBound
            names.append((tag, name))
        }
        let expected = sourceNames.values
        guard expected.contains(where: { key in
            found.filter { $0 == key }.count < expected.filter { $0 == key }.count
        }) else { return nil }
        input += source[cursor...]
        return Retry(input: input, names: names, digits: source.filter(\.isNumber))
    }

    /// Permit a name, but keep the interpreter's protection against reading a
    /// failed translation of an entire English sentence back to the listener.
    func acceptUnchanged(vietnamese: Set<String>) -> Bool {
        if literal != nil { return true }
        guard !tokens.isEmpty, tokens.count <= 3 else { return false }
        return tokens.allSatisfy { range in
            let word = source[range]
            let key = word.lowercased()
            return word.count >= 2 && word.first?.isUppercase == true &&
                !Self.ordinary.contains(key) && !vietnamese.contains(key)
        }
    }

    /// Empty means normal Vietnamese. Adjacent English words share a single
    /// synthesis request. Initialisms expand only for speech, never captions.
    func parts(for speech: String, vietnamese: Set<String>, useEnglishVoice: Bool) -> [SpeechPart] {
        guard useEnglishVoice else { return [] }
        var result: [SpeechPart] = []
        var cursor = speech.startIndex
        for range in Self.ranges(in: speech) {
            let token = String(speech[range])
            let key = token.lowercased()
            guard spellings.contains(key), token.utf8.allSatisfy({ $0 < 128 }),
                  token.allSatisfy(\.isLetter) else { continue }
            let isFixed = protected(speech[range]) != nil
            if fixed[key] != nil && !isFixed { continue }
            guard isFixed || (key.count >= 2 && !vietnamese.contains(key) &&
                  !Self.ordinary.contains(key) && !["kg","km","mg","ml","usd","cm","pm","am"].contains(key))
            else { continue }
            let gap = String(speech[cursor..<range.lowerBound])
            let name = Self.initials.contains(token) ? token.map(String.init).joined(separator: " ") : token
            if gap.contains(where: { $0.isLetter || $0.isNumber }) {
                result.append(.init(text: gap, english: false))
            } else if result.last?.english == true && gap.allSatisfy({ $0.isWhitespace || $0 == "-" }) {
                result[result.count - 1].text += " " + name
                cursor = range.upperBound
                continue
            } else if !result.isEmpty {
                result[result.count - 1].text += gap
            }
            result.append(.init(text: name, english: true))
            cursor = range.upperBound
        }
        guard !result.isEmpty else { return [] }
        let tail = String(speech[cursor...])
        if tail.contains(where: { $0.isLetter || $0.isNumber }) {
            result.append(.init(text: tail, english: false))
        } else { result[result.count - 1].text += tail }
        return result.map { SpeechPart(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), english: $0.english) }
    }
}
