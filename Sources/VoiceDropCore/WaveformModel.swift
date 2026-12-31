import Foundation

/// Smoothing and bar mapping for the capsule waveform. Pure math, no drawing.
public struct WaveformModel: Sendable {
    public static let floor = 0.08

    private let historyLength: Int
    private var history: [Double]   // index 0 is the newest sample
    private var target: Double = 0
    private var smoothed: Double = 0

    public init(historyLength: Int = 120) {
        let n = max(1, historyLength)
        self.historyLength = n
        self.history = [Double](repeating: 0, count: n)
    }

    /// Sets the level the smoothing moves towards. Bad values become 0 or 1.
    public mutating func push(_ level: Float) {
        guard level.isFinite, level > 0 else { target = 0; return }
        target = Double(min(level, 1))
    }

    /// Call once per display frame.
    public mutating func tick() {
        smoothed += (target - smoothed) * (target > smoothed ? 0.35 : 0.12)
        history.insert(smoothed, at: 0)
        history.removeLast()
    }

    public func bars(count: Int) -> [Double] {
        guard count > 0 else { return [] }
        let span = min(Double(historyLength - 1), Double(count) * 1.6)
        return (0..<count).map { i in
            let k = count == 1 ? 0.5 : Double(i) / Double(count - 1)
            let env = 0.35 + 0.65 * sin(Double.pi * k)
            let index = min(historyLength - 1, max(0, Int((1 - k) * span)))
            let v = history[index] * env * 1.15
            return min(1, max(Self.floor, v))
        }
    }
}
