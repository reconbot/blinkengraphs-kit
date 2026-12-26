// spec rules/probe-stats.md, "Shown latency".

/// The one latency a Probe's card shows for its window.
public enum ShownLatency {
    /// The aggregate of the latency window's replies, ranked as for raw values (rules/graph-aggregate.md).
    /// The window is measured back from now. `.p95`, the default, is the Probe stats' `rtt_ms`.
    public static func value(_ results: [ProbeResult], aggregate: Aggregate,
                             now: Double, windowSeconds: Double) -> Double? {
        aggregate.value(ofSamples: results.filter { $0.at > now - windowSeconds && $0.at <= now }.compactMap(\.rttMs))
    }
}
