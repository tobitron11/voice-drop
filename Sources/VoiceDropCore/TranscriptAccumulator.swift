import Foundation

/// Collects what a recognizer reports for one recording so that nothing said
/// earlier is ever overwritten.
///
/// A recognizer sends growing partial results, each one replacing the last
/// (`"Ich"`, `"Ich gehe"`, `"Ich gehe nach"`). After a thought pause some
/// recognizers start over and report only the new part, without calling the
/// first part final. Taking the newest text as the whole transcript then loses
/// everything before the pause. This type tells the two cases apart: a result
/// that still agrees with the current partial is the same segment, one that
/// does not starts a new segment and the old one is kept.
///
/// When in doubt it keeps both. A wrong "new segment" can repeat a few words;
/// a wrong "same segment" would lose speech.
public struct TranscriptAccumulator: Equatable, Sendable {
    /// Finished segments, joined by a space.
    public private(set) var committed = ""
    /// The segment still being refined.
    public private(set) var current = ""

    public init() {}

    /// Everything so far.
    public var text: String { Self.join(committed, current) }

    public mutating func reset() {
        committed = ""
        current = ""
    }

    /// A result from the recognizer. An empty one never removes text.
    public mutating func update(_ incoming: String, isFinal: Bool) {
        let new = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        if !new.isEmpty {
            if !committed.isEmpty, Self.startsWith(new, prefix: committed) {
                // The recognizer reported everything again (a cumulative final).
                committed = ""
                current = new
            } else if current.isEmpty || Self.continues(current, new) {
                current = new
            } else {
                committed = Self.join(committed, current)
                current = new
            }
        }
        if isFinal {
            committed = Self.join(committed, current)
            current = ""
        }
    }

    // MARK: Decision

    /// True when `new` is a newer version of `previous` and not a fresh start.
    /// The words of `previous` must agree with the start of `new`; a few words
    /// at the end may differ, because that is where a recognizer still revises.
    static func continues(_ previous: String, _ new: String) -> Bool {
        let old = words(previous)
        let fresh = words(new)
        guard !old.isEmpty else { return true }
        guard !fresh.isEmpty else { return true }
        var agreeing = 0
        for (a, b) in zip(old, fresh) {
            guard similar(a, b) else { break }
            agreeing += 1
        }
        let mayDiffer = old.count / 3
        return agreeing >= max(1, old.count - mayDiffer)
    }

    private static func startsWith(_ text: String, prefix: String) -> Bool {
        let t = words(text)
        let p = words(prefix)
        guard !p.isEmpty, t.count >= p.count else { return false }
        return zip(p, t).allSatisfy { similar($0, $1) }
    }

    /// Lowercase words without punctuation.
    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    /// The same word, a word still being spoken ("ge" → "gehe"), or a one-letter correction.
    private static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        if short.count >= 2, long.hasPrefix(short) { return true }
        guard short.count >= 4 else { return false }
        return editDistanceAtMostOne(Array(a), Array(b))
    }

    private static func editDistanceAtMostOne(_ a: [Character], _ b: [Character]) -> Bool {
        if abs(a.count - b.count) > 1 { return false }
        var i = 0, j = 0, edits = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                i += 1; j += 1
                continue
            }
            edits += 1
            if edits > 1 { return false }
            if a.count > b.count { i += 1 } else if b.count > a.count { j += 1 } else { i += 1; j += 1 }
        }
        return edits + (a.count - i) + (b.count - j) <= 1
    }

    private static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }
}
