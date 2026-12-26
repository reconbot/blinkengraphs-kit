// rules/hop-trace.md
import Foundation

public struct HopResult: Codable, Equatable, Sendable {
    public var ttl: Int
    public var addr: String?
    public var rttMs: Double?
    public var reached: Bool

    public init(ttl: Int, addr: String?, rttMs: Double?, reached: Bool) {
        self.ttl = ttl; self.addr = addr; self.rttMs = rttMs; self.reached = reached
    }

    enum CodingKeys: String, CodingKey { case ttl, addr, rttMs = "rtt_ms", reached }
}

public struct HopRow: Codable, Equatable, Sendable {
    public var ttl: Int
    public var addr: String?
    public var sent: Int
    public var loss: Double
    public var lastMs: Double?
    public var bestMs: Double?
    public var avgMs: Double?
    public var p95Ms: Double?
    public var worstMs: Double?
    /// The latency graph: one entry per sweep, oldest first, nil where this hop timed out or
    /// wasn't sent to, so every row's entries line up (spec rules/hop-trace.md, "Latency graph").
    public var rtts: [Double?] = []

    public init(ttl: Int, addr: String?, sent: Int, loss: Double,
                lastMs: Double?, bestMs: Double?, avgMs: Double?, p95Ms: Double?, worstMs: Double?, rtts: [Double?] = []) {
        self.ttl = ttl; self.addr = addr; self.sent = sent; self.loss = loss
        self.lastMs = lastMs; self.bestMs = bestMs; self.avgMs = avgMs; self.p95Ms = p95Ms; self.worstMs = worstMs
        self.rtts = rtts
    }

    // `rtts` is left out: it is for drawing, and hop-table vectors don't carry it.
    enum CodingKeys: String, CodingKey {
        case ttl, addr, sent, loss
        case lastMs = "last_ms", bestMs = "best_ms", avgMs = "avg_ms", p95Ms = "p95_ms", worstMs = "worst_ms"
    }
}

/// Recording half of a Hop Trace: per-TTL results and the hop table.
/// Sweeping (sending the Probes) is platform code.
public struct HopTrace: Sendable {
    private struct Hop: Sendable {
        var addr: String?
        var results: [(sweep: Int, result: HopResult)] = []
    }

    public let hopWindow: Int
    /// How many of a Hop's newest results `p95Ms` reads.
    public let latencyWindow: Int
    private var hops: [Int: Hop] = [:]
    private var sweeps = 0

    public init(hopWindow: Int, latencyWindow: Int) {
        self.hopWindow = hopWindow; self.latencyWindow = latencyWindow
    }

    /// The lowest TTL at which the Target answered, once known.
    public var pathLength: Int? {
        hops.filter { $0.value.results.contains(where: \.result.reached) }.keys.min()
    }

    /// One sweep's results, in any order. An empty sweep sent nothing and isn't counted.
    public mutating func record(sweep: [HopResult]) {
        guard !sweep.isEmpty else { return }
        sweeps += 1
        // Highest TTL first: past the host every TTL is `reached`, and the lowest reached one,
        // recorded last, prunes the rows above it.
        for r in sweep.sorted(by: { $0.ttl > $1.ttl }) { record(r) }
    }

    private mutating func record(_ r: HopResult) {
        var hop = hops[r.ttl] ?? Hop()
        if let addr = r.addr { hop.addr = addr }
        hop.results.append((sweeps, r))
        if hop.results.count > hopWindow { hop.results.removeFirst(hop.results.count - hopWindow) }
        hops[r.ttl] = hop
        if r.reached { hops = hops.filter { $0.key <= r.ttl } }
    }

    /// One row of the hop table as shown: a hop, or a run of two or more consecutive silent
    /// hops (no `addr`: no router has answered there) folded into one. Display only (spec
    /// rules/hop-trace.md, "Silent hops"; `vectors/hop-display`).
    public enum Line: Equatable, Sendable {
        case hop(HopRow)
        case silent(ClosedRange<Int>)

        public var ttl: Int {
            switch self {
            case .hop(let row): row.ttl
            case .silent(let ttls): ttls.lowerBound
            }
        }
    }

    public static func foldingSilentHops(_ rows: [HopRow]) -> [Line] {
        var out: [Line] = []
        var i = 0
        while i < rows.count {
            var j = i
            while rows[i].addr == nil, j + 1 < rows.count, rows[j + 1].addr == nil, rows[j + 1].ttl == rows[j].ttl + 1 {
                j += 1
            }
            out.append(j > i ? .silent(rows[i].ttl...rows[j].ttl) : .hop(rows[i]))
            i = j + 1
        }
        return out
    }

    /// The top of the one scale every graph in the table shares, in ms, from 0
    /// (spec rules/hop-trace.md, "Latency graph").
    public static func latencyTop(_ rows: [HopRow]) -> Double {
        GraphScale.niceCeiling(max(rows.flatMap(\.rtts).compactMap { $0 }.max() ?? 1, 1))
    }

    /// `rtts` cut where the graph's line breaks: runs of consecutive replies as (sweep index,
    /// RTT). A run of one is a dot.
    public static func latencyRuns(_ rtts: [Double?]) -> [[(sweep: Int, ms: Double)]] {
        var out: [[(sweep: Int, ms: Double)]] = []
        var broken = true
        for (i, rtt) in rtts.enumerated() {
            guard let rtt else { broken = true; continue }
            if broken { out.append([]) }
            out[out.count - 1].append((i, rtt))
            broken = false
        }
        return out
    }

    /// A sweep as its `trace://` Probe's Round: the host's RTT when it answered, nil (a
    /// failure) when it didn't. The lowest TTL that reached it is the path's end.
    public static func roundRTT(_ sweep: [HopResult]) -> Double? {
        sweep.filter(\.reached).min { $0.ttl < $1.ttl }?.rttMs
    }

    public var table: [HopRow] {
        let drawn = min(sweeps, hopWindow)
        return hops.keys.sorted().map { ttl in
            let hop = hops[ttl]!
            let replies = hop.results.compactMap(\.result.rttMs)
            var rtts = [Double?](repeating: nil, count: drawn)
            for (sweep, result) in hop.results where sweep > sweeps - drawn {
                rtts[sweep - (sweeps - drawn) - 1] = result.rttMs
            }
            return HopRow(
                ttl: ttl,
                addr: hop.addr,
                sent: hop.results.count,
                loss: hop.results.isEmpty ? 0 : 1 - Double(replies.count) / Double(hop.results.count),
                lastMs: hop.results.last?.result.rttMs,
                bestMs: replies.min(),
                avgMs: replies.isEmpty ? nil : replies.reduce(0, +) / Double(replies.count),
                p95Ms: Aggregate.p95.value(ofSamples: hop.results.suffix(latencyWindow).compactMap(\.result.rttMs)),
                worstMs: replies.max(),
                rtts: rtts
            )
        }
    }
}
