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
    public var worstMs: Double?

    public init(ttl: Int, addr: String?, sent: Int, loss: Double,
                lastMs: Double?, bestMs: Double?, avgMs: Double?, worstMs: Double?) {
        self.ttl = ttl; self.addr = addr; self.sent = sent; self.loss = loss
        self.lastMs = lastMs; self.bestMs = bestMs; self.avgMs = avgMs; self.worstMs = worstMs
    }

    enum CodingKeys: String, CodingKey {
        case ttl, addr, sent, loss
        case lastMs = "last_ms", bestMs = "best_ms", avgMs = "avg_ms", worstMs = "worst_ms"
    }
}

/// Recording half of a Hop Trace: per-TTL results and the hop table.
/// Sweeping (sending the Probes) is platform code.
public struct HopTrace: Sendable {
    private struct Hop: Sendable { var addr: String?; var results: [HopResult] = [] }

    public let hopWindow: Int
    private var hops: [Int: Hop] = [:]

    public init(hopWindow: Int) { self.hopWindow = hopWindow }

    /// The lowest TTL at which the Target answered, once known.
    public var pathLength: Int? {
        hops.filter { $0.value.results.contains(where: \.reached) }.keys.min()
    }

    public mutating func record(_ r: HopResult) {
        var hop = hops[r.ttl] ?? Hop()
        if let addr = r.addr { hop.addr = addr }
        hop.results.append(r)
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

    /// A sweep as its `trace://` Probe's Round: the host's RTT when it answered, nil (a
    /// failure) when it didn't. The lowest TTL that reached it is the path's end.
    public static func roundRTT(_ sweep: [HopResult]) -> Double? {
        sweep.filter(\.reached).min { $0.ttl < $1.ttl }?.rttMs
    }

    public var table: [HopRow] {
        hops.keys.sorted().map { ttl in
            let hop = hops[ttl]!
            let replies = hop.results.compactMap(\.rttMs)
            return HopRow(
                ttl: ttl,
                addr: hop.addr,
                sent: hop.results.count,
                loss: hop.results.isEmpty ? 0 : 1 - Double(replies.count) / Double(hop.results.count),
                lastMs: hop.results.last?.rttMs,
                bestMs: replies.min(),
                avgMs: replies.isEmpty ? nil : replies.reduce(0, +) / Double(replies.count),
                worstMs: replies.max()
            )
        }
    }
}
