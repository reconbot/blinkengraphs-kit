// rules/probe-stats.md
import Foundation

/// One Round's result for a network Probe: a success with its RTT, or a failure (a timeout, or
/// an error such as a failed TLS handshake). A Probe that sends nothing records no result.
public struct ProbeResult: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case success, failure }

    public var at: Double
    /// Nil on a failure.
    public var rttMs: Double?
    public var status: Status { rttMs == nil ? .failure : .success }

    public init(at: Double, rttMs: Double?) { self.at = at; self.rttMs = rttMs }

    enum CodingKeys: String, CodingKey { case at, rttMs = "rtt_ms", status }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decode(Double.self, forKey: .at)
        let status = try c.decode(Status.self, forKey: .status)
        rttMs = status == .success ? try c.decode(Double.self, forKey: .rttMs) : nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(at, forKey: .at)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(rttMs, forKey: .rttMs)
    }
}

public struct ProbeStats: Codable, Equatable, Sendable {
    public var loss: Double
    public var rttMs: Double?
    public var baselineMs: Double?
    public var jitterMs: Double?

    public init(loss: Double, rttMs: Double?, baselineMs: Double?, jitterMs: Double?) {
        self.loss = loss; self.rttMs = rttMs; self.baselineMs = baselineMs; self.jitterMs = jitterMs
    }

    enum CodingKeys: String, CodingKey {
        case loss, rttMs = "rtt_ms", baselineMs = "baseline_ms", jitterMs = "jitter_ms"
    }
}

extension ProbeStats {
    /// `max(recent_window_s, 3 × interval_s)`, or the same from `latency_window_s`: a slow Probe's loss rests on more than one Round.
    public static func windowSeconds(recent: Double, interval: Double) -> Double { max(recent, 3 * interval) }

    /// A Probe's stats at `now`: its window is the results with `at > now − window_s`, measured
    /// back from now so results from before a Pause age out. Nil when the window is empty.
    /// `loss` is the share of the window's Rounds that failed. `rttMs` reads the shorter latency
    /// window, `at > now − latency_window_s`, and is nil when nothing replied in it. The baseline spans every RTT Raw
    /// keeps, `at > now − raw_s`.
    public static func of(_ results: [ProbeResult], now: Double, windowSeconds: Double, latencySeconds: Double,
                          rawSeconds: Double) -> ProbeStats? {
        let window = results.filter { $0.at > now - windowSeconds && $0.at <= now }
        guard !window.isEmpty else { return nil }
        let replies = window.compactMap(\.rttMs)
        let loss = 1 - Double(replies.count) / Double(window.count)

        let rtt = ShownLatency.value(results, aggregate: .p95, now: now, windowSeconds: latencySeconds)

        let all = results.filter { $0.at > now - rawSeconds && $0.at <= now }.compactMap(\.rttMs).sorted()
        let baseline = all.isEmpty ? nil : all[(all.count - 1) * 10 / 100]

        let jitter: Double? = replies.count < 2 ? nil
            : zip(replies, replies.dropFirst()).map { abs($1 - $0) }.reduce(0, +) / Double(replies.count - 1)

        return ProbeStats(loss: loss, rttMs: rtt, baselineMs: baseline, jitterMs: jitter)
    }
}
