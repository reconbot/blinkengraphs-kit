/// The sweep being read across a Hop Trace, counted back from the newest, and the row the
/// pointer is on (spec rules/hop-trace.md, "Latency graph"). Counted back, so it stays under a
/// still pointer as new sweeps arrive.
public struct HopReading: Equatable, Sendable {
    public var ttl: Int
    public var age: Int

    public init(ttl: Int, age: Int) { self.ttl = ttl; self.age = age }

    /// The reading under `x` in `row`'s graph, `width` wide with room for `window` sweeps; nil
    /// left of the oldest one.
    public init?(_ row: HopRow, at x: Double, width: Double, window: Int) {
        guard width > 0, window > 1 else { return nil }
        let age = max(0, Int(((width - x) / width * Double(window - 1)).rounded()))
        guard age < row.rtts.count else { return nil }
        self.init(ttl: row.ttl, age: age)
    }

    /// "Latest round", "1 round ago", "12 rounds ago".
    public var when: String {
        switch age {
        case 0: "Latest round"
        case 1: "1 round ago"
        default: "\(age) rounds ago"
        }
    }

    /// `row`'s RTT in this sweep, whichever row the pointer is on; nil where that Hop timed out,
    /// wasn't sent to, or wasn't known yet.
    public func rtt(in row: HopRow) -> Double? {
        row.rtts.indices.contains(row.rtts.count - 1 - age) ? row.rtts[row.rtts.count - 1 - age] : nil
    }
}
