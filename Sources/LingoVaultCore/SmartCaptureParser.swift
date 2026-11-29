import Foundation

public struct SmartCaptureResult: Equatable, Sendable {
    public var frontText: String
    public var backText: String
    public var cardKind: CardKind
    public var contentDomain: ContentDomain

    public init(
        frontText: String,
        backText: String,
        cardKind: CardKind,
        contentDomain: ContentDomain
    ) {
        self.frontText = frontText
        self.backText = backText
        self.cardKind = cardKind
        self.contentDomain = contentDomain
    }
}

public enum SmartCaptureParser {
    public static func parse(_ input: String) -> SmartCaptureResult {
        let cleaned = input
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleaned.isEmpty else {
            return SmartCaptureResult(
                frontText: "",
                backText: "",
                cardKind: .term,
                contentDomain: .language
            )
        }

        let nonEmptyLines = cleaned
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Explicit line structure is a stronger signal than punctuation. Trying the
        // inline separators first would let a colon anywhere in a multi-line capture
        // pull the answer — and an embedded newline — up into the front text.
        //
        // An unambiguous separator *inside the first line* still wins, though: pasting
        // "term - meaning" followed by a usage note should not put the meaning on the
        // question face. The ambiguous colons are excluded from that check.
        if nonEmptyLines.count >= 2 {
            let remainder = nonEmptyLines.dropFirst().joined(separator: "\n")
            if let split = splitInline(nonEmptyLines[0], separators: Self.unambiguousSeparators) {
                return classify(front: split.front, back: "\(split.back)\n\(remainder)")
            }
            return classify(front: nonEmptyLines[0], back: remainder)
        }

        if let split = splitInline(cleaned) {
            return classify(front: split.front, back: split.back)
        }

        return classify(front: cleaned, back: "")
    }

    /// Separators that cannot plausibly occur inside an ordinary term.
    private static let unambiguousSeparators = ["\t", " :: ", " - ", " — ", " → ", " => "]
    /// Everything above plus the ambiguous forms, which need the guards below.
    private static let allSeparators = ["\t", " :: ", "::", " - ", " — ", " → ", " => ", "：", ":"]

    private static func splitInline(
        _ input: String,
        separators: [String] = allSeparators
    ) -> (front: String, back: String)? {
        for separator in separators {
            let parts = input.components(separatedBy: separator)
            guard parts.count >= 2 else { continue }
            let front = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let back = parts.dropFirst().joined(separator: separator).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !front.isEmpty, !back.isEmpty else { continue }
            guard isPlausibleSplit(separator: separator, front: front, back: back) else { continue }
            return (front, back)
        }
        return nil
    }

    /// Rejects splits on separators that also occur *inside* ordinary values: URL schemes
    /// and clock times for the bare colon, and C++/Rust-style scope resolution for a bare
    /// `::` (the spaced ` :: ` form is checked first and is unambiguous).
    private static func isPlausibleSplit(
        separator: String,
        front: String,
        back: String
    ) -> Bool {
        if separator == "::" {
            // "std::vector" is one term; "std::vector :: 动态数组" was already matched by
            // the spaced form before this is reached.
            return false
        }
        guard separator == ":" || separator == "：" else { return true }
        if back.hasPrefix("//") { return false }
        // A colon adjacent to another colon is part of a `::` scope operator, not a
        // separator — "std::vector" must stay one term.
        if back.hasPrefix(":") || front.hasSuffix(":") { return false }
        return !isClockLike(front: front, back: back)
    }

    /// Matches h:mm and h:mm:ss, where every colon-separated component is numeric.
    private static func isClockLike(front: String, back: String) -> Bool {
        let components = [front] + back.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        return components.allSatisfy { component in
            !component.isEmpty && component.allSatisfy(\.isNumber)
        }
    }

    private static func classify(front: String, back: String) -> SmartCaptureResult {
        let cardKind: CardKind
        if front.contains("_____") || back.contains("_____") {
            cardKind = .cloze
        } else if front.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") {
            cardKind = .qa
        } else if back.isEmpty {
            cardKind = .term
        } else {
            cardKind = .term
        }

        let contentDomain: ContentDomain
        if looksLikeLanguageStudy(front: front, back: back) {
            contentDomain = .language
        } else if cardKind == .qa {
            contentDomain = .knowledge
        } else {
            contentDomain = .mixed
        }

        return SmartCaptureResult(
            frontText: front,
            backText: back,
            cardKind: cardKind,
            contentDomain: contentDomain
        )
    }

    private static func looksLikeLanguageStudy(front: String, back: String) -> Bool {
        let latinLike = front.range(of: "[A-Za-z]", options: .regularExpression) != nil
        let cjkLike = back.range(of: "\\p{Han}", options: .regularExpression) != nil
        if latinLike && (cjkLike || back.isEmpty) {
            return true
        }
        let simpleTerm = !front.contains(" ") || front.split(separator: " ").count <= 4
        return simpleTerm && !front.hasSuffix("?")
    }
}
