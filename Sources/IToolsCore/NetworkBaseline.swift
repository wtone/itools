import Foundation

public struct NetworkBaseline {
    public typealias Counters = (received: UInt64, sent: UInt64)
    private var previous: (time: TimeInterval, counters: [String: Counters])?

    public init() {}

    public mutating func update(_ counters: [String: Counters], at now: TimeInterval) -> (download: Double, upload: Double)? {
        defer { self.previous = counters.isEmpty ? nil : (now, counters) }
        guard let previous else { return nil }
        let elapsed = now - previous.time
        guard elapsed > 0, elapsed.isFinite else { return nil }
        var received = 0.0, sent = 0.0
        var comparable = false
        for (name, current) in counters {
            guard let old = previous.counters[name], current.received >= old.received, current.sent >= old.sent else { continue }
            received += Double(current.received - old.received)
            sent += Double(current.sent - old.sent)
            comparable = true
        }
        return comparable ? (received / elapsed, sent / elapsed) : nil
    }
}
