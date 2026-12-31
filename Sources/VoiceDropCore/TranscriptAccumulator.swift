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
    /// Where the current segment starts in the audio, when the recognizer says.
    private var currentStart: Double?
    /// Where the very first segment of the recording starts.
    private var firstStart: Double?

    public init() {}

    /// Everything so far.
    public var text: String { Self.join(committed, current) }

    public mutating func reset() {
        committed = ""
        current = ""
        currentStart = nil
        firstStart = nil
    }

    /// A segment whose first word starts this much later than the one before
    /// is a new segment: a revision never moves the start of its own text.
    static let newSegmentGap = 0.5

    /// A result from the recognizer. An empty or punctuation-only one never
    /// removes text. `segmentStart` is the audio time of the result's first
    /// word (Apple reports it); nil when unknown.
    public mutating func update(_ incoming: String, isFinal: Bool, segmentStart: Double? = nil) {
        let new = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        if !Self.words(new).isEmpty {
            if !committed.isEmpty, !startsLaterThanTheRecording(segmentStart),
               Self.holdsEverything(new, committed: committed, current: current, isFinal: isFinal) {
                // The recognizer reported everything again (a cumulative final).
                committed = ""
                current = new
                currentStart = segmentStart
                firstStart = segmentStart ?? firstStart
            } else if current.isEmpty {
                current = new
                currentStart = segmentStart
                if firstStart == nil { firstStart = segmentStart }
            } else if startsLater(segmentStart) || !Self.continues(current, new, isFinal: isFinal) {
                committed = Self.join(committed, current)
                current = new
                currentStart = segmentStart
            } else {
                current = new
                if currentStart == nil { currentStart = segmentStart }
            }
        }
        if isFinal {
            committed = Self.join(committed, current)
            current = ""
            currentStart = nil
        }
    }

    /// A result that starts well after the recording's first word cannot be a
    /// repeat of the whole recording.
    private func startsLaterThanTheRecording(_ start: Double?) -> Bool {
        guard let start, let firstStart else { return false }
        return start - firstStart > Self.newSegmentGap
    }

    private func startsLater(_ start: Double?) -> Bool {
        guard let start, let currentStart else { return false }
        return start - currentStart > Self.newSegmentGap
    }

    // MARK: Decision

    /// True when `new` is a newer version of `previous` and not a fresh start.
    /// The words of `previous` must agree with the start of `new`. A recognizer
    /// still revises the end of a longer partial, so a few words there may
    /// differ; a short partial must agree completely. The final result of a
    /// segment may also format what was said (numbers as digits), so it only
    /// has to agree on about half.
    static func continues(_ previous: String, _ new: String, isFinal: Bool = false) -> Bool {
        let old = words(previous)
        let fresh = words(new)
        guard !old.isEmpty else { return true }
        guard !fresh.isEmpty else { return true }
        // Two different numbers are two different statements.
        let oldNumbers = Set(old.filter { $0.contains(where: \.isNumber) })
        let newNumbers = Set(fresh.filter { $0.contains(where: \.isNumber) })
        if !oldNumbers.isEmpty, !newNumbers.isEmpty, oldNumbers != newNumbers { return false }
        var agreeing = 0
        for (a, b) in zip(old, fresh) {
            guard similar(a, b) else { break }
            agreeing += 1
        }
        let needed: Int
        if isFinal {
            // A final may format the middle ("um zehn Uhr" → "Um 10 Uhr."): the start and the end agree then.
            var tail = 0
            for (a, b) in zip(old.reversed(), fresh.reversed()) {
                guard similar(a, b) else { break }
                tail += 1
            }
            agreeing = min(old.count, fresh.count, agreeing + tail)
            needed = max(1, (old.count + 1) / 2)
        } else if old.count <= 3 {
            needed = old.count
        } else {
            needed = old.count - old.count / 3
        }
        return agreeing >= needed
    }

    /// `new` repeats the committed text and then carries on with (a version of)
    /// the current segment, so keeping all three would say everything twice.
    private static func holdsEverything(_ new: String, committed: String, current: String, isFinal: Bool) -> Bool {
        guard !committed.isEmpty else { return false }
        let t = words(new)
        let c = words(committed)
        guard c.count <= t.count, zip(c, t).allSatisfy({ similar($0, $1) }) else { return false }
        let rest = t.dropFirst(c.count).joined(separator: " ")
        return current.isEmpty || continues(current, rest, isFinal: isFinal)
    }

    /// Lowercase words without punctuation.
    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    /// The same word, a word still being spoken ("ge" → "gehe"), or a
    /// one-letter correction. Anything with a digit must match exactly: 2025
    /// and 2026, or 12 and 120, are different numbers.
    private static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        if a.contains(where: \.isNumber) || b.contains(where: \.isNumber) { return false }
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
