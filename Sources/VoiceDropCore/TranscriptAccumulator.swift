import Foundation

/// Collects what a recognizer reports for one recording so that nothing said
/// earlier is ever overwritten, and nothing is said twice.
///
/// How Apple's on-device recognizer behaves (seen in a speech log): while you
/// speak it sends partial results that each replace the last, and it rewrites
/// freely ("Eins" → "1.2" → "1 2,3"). After a pause it sends the part once
/// more with its words timed ("settled"), then starts over and reports only
/// what you say next, without ever calling the first part final.
///
/// So: partial results replace the current part, a settled or final result
/// closes it, and the next result starts a new part. As a fallback for a
/// restart without a settled result, a different text after a long silence
/// also starts a new part.
public struct TranscriptAccumulator: Equatable, Sendable {
    /// Closed parts, joined by a space.
    public private(set) var committed = ""
    /// The part still being refined.
    public private(set) var current = ""
    /// The last closed part, to drop the same settled result sent twice.
    private var lastClosed = ""
    /// When the last result with text arrived.
    private var lastTime: Double?

    public init() {}

    /// Everything so far.
    public var text: String { Self.join(committed, current) }

    public mutating func reset() {
        committed = ""
        current = ""
        lastClosed = ""
        lastTime = nil
    }

    /// A different text this long after the previous result is a fresh start.
    /// Revisions arrive while you speak, well within this.
    static let restartGap = 2.0

    /// A result from the recognizer. `settled`: the recognizer has timed these
    /// words, so this part is done (Apple). `at`: when it arrived (monotonic
    /// seconds). An empty or punctuation-only result never removes text.
    public mutating func update(
        _ incoming: String, isFinal: Bool, settled: Bool = false,
        at time: Double = ProcessInfo.processInfo.systemUptime
    ) {
        let new = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        let closes = isFinal || settled
        if !Self.words(new).isEmpty {
            if current.isEmpty, settled, Self.words(new) == Self.words(lastClosed) {
                // The same settled part again: already kept.
                lastTime = time
                return
            }
            if isFinal, !committed.isEmpty, Self.repeatsEverything(new, committed: committed) {
                // The final reports the whole recording again.
                committed = ""
                current = new
            } else if current.isEmpty || closes {
                current = new
            } else if let lastTime, time - lastTime >= Self.restartGap, !Self.continues(current, new) {
                committed = Self.join(committed, current)
                current = new
            } else {
                current = new
            }
            lastTime = time
        }
        if closes, !current.isEmpty {
            lastClosed = current
            committed = Self.join(committed, current)
            current = ""
        }
    }

    // MARK: Decisions

    /// After a long silence: is `new` a newer version of `previous` (it starts
    /// with most of its words), or something new?
    static func continues(_ previous: String, _ new: String) -> Bool {
        let old = words(previous)
        let fresh = words(new)
        guard !old.isEmpty, !fresh.isEmpty else { return true }
        var agreeing = 0
        for (a, b) in zip(old, fresh) {
            guard similar(a, b) else { break }
            agreeing += 1
        }
        return agreeing >= max(1, old.count - old.count / 3)
    }

    /// A final that begins with everything already closed.
    private static func repeatsEverything(_ new: String, committed: String) -> Bool {
        let t = words(new)
        let c = words(committed)
        guard !c.isEmpty, c.count <= t.count else { return false }
        return zip(c, t).allSatisfy { similar($0, $1) }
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
