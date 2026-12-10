import Foundation

/// Text recognised so far: confirmed (`finalized`) plus the still-changing tail (`volatile`).
public struct Transcript: Sendable, Equatable {
    public var finalized = ""
    public var volatile = ""

    public init(finalized: String = "", volatile: String = "") {
        self.finalized = finalized
        self.volatile = volatile
    }

    public var text: String {
        (finalized + volatile).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isEmpty: Bool { text.isEmpty }

    /// Applies a transcriber result. Final results are appended; volatile ones replace the tail.
    public mutating func apply(_ segment: String, isFinal: Bool) {
        if isFinal {
            finalized = Self.join(finalized, segment)
            volatile = ""
        } else {
            volatile = finalized.isEmpty ? segment : Self.join("", segment, leadingSpace: Self.needsSpace(after: finalized, before: segment))
        }
    }

    /// Combines `draft` (text typed before dictation) with the transcript.
    public func merged(into draft: String) -> String {
        let spoken = text
        guard !spoken.isEmpty else { return draft }
        let base = draft.trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty else { return spoken }
        return base + (Self.needsSpace(after: base, before: spoken) ? " " : "") + spoken
    }

    private static func join(_ a: String, _ b: String, leadingSpace: Bool? = nil) -> String {
        let trimmed = b.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return a }
        guard !a.isEmpty else { return leadingSpace == true ? " " + trimmed : trimmed }
        return a + (needsSpace(after: a, before: trimmed) ? " " : "") + trimmed
    }

    /// Spaces separate words in Latin scripts but not in Japanese or Chinese.
    static func needsSpace(after a: String, before b: String) -> Bool {
        guard let last = a.unicodeScalars.last, let first = b.unicodeScalars.first else { return false }
        return !isCJK(last) && !isCJK(first) && !CharacterSet.whitespaces.contains(last)
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF: true
        default: false
        }
    }
}
