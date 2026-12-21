import Foundation

struct BackoffPolicy: Sendable {
    let base: Duration
    let cap: Duration
    let jitter: @Sendable () -> Double

    init(
        base: Duration = .milliseconds(500),
        cap: Duration = .seconds(10),
        jitter: @escaping @Sendable () -> Double = { Double.random(in: 0.5...1.0) }
    ) {
        self.base = base
        self.cap = cap
        self.jitter = jitter
    }

    func delay(attempt: Int) -> Duration {
        let baseMs = Self.milliseconds(of: base)
        let capMs = Self.milliseconds(of: cap)
        let exponent = min(max(attempt, 0), 62)
        let rawMs = min(capMs, baseMs * pow(2.0, Double(exponent)))
        let jitteredMs = max(0, rawMs * jitter())
        return .milliseconds(Int64(jitteredMs.rounded()))
    }

    private static func milliseconds(of duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
    }
}
