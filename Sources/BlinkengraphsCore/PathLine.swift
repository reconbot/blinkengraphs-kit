// spec rules/path.md
/// The Path: this device, the Gateway, the ISP and the target in one line, each stop in the
/// color of its loss, so where the loss starts shows where the fault is.
public struct PathLine: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case device, gateway, isp, target }

    public struct Stop: Equatable, Sendable {
        public var kind: Kind
        public var rttMs: Double?
        /// Nil for the device, which has no measurement of its own.
        public var loss: Double?
        public var severity: Severity
        /// The ISP stop's hop.
        public var hop: HopRow?
        /// The target's Probe label.
        public var label: String?
    }

    public var stops: [Stop]

    /// The line from Diagnostics' stats and hop tables, or nil without an Internet member that
    /// has stats. The target is the first Internet member in role order; the hops are the
    /// first `trace-*` member's table that has a row.
    public init?(layout: ProbeLayout, stats: [Probe: ProbeStats], hops: [Probe: [HopRow]]) {
        let member = { (role: Role) in layout.entries.first { $0.role == role } }
        let internet = Role.allCases.filter(\.isInternet).compactMap(member)
        guard let target = internet.first(where: { stats[$0.probe] != nil }),
              let targetStats = stats[target.probe] else { return nil }
        let table = [Role.traceIP4, .traceIP6].compactMap(member).compactMap { hops[$0.probe] }.first { !$0.isEmpty }
        self.init(gateway: member(.gateway).flatMap { stats[$0.probe] }, target: targetStats,
                  label: target.label, hops: table)
    }

    /// The vectors' inputs: `vectors/path`.
    public init(gateway: ProbeStats?, target: ProbeStats, label: String? = nil, hops: [HopRow]?, local: Bool = false) {
        var stops = [Stop(kind: .device, rttMs: nil, loss: nil, severity: .ok)]
        if let gateway {
            // What reaches the target has passed the Gateway, so it only ignores its own pings. The
            // way to a target on the same network needn't pass it.
            let ignoresPing = !local && (gateway.loss >= 1 ? target.loss < 0.5 : target.loss < min(0.05, gateway.loss / 2))
            stops.append(Stop(kind: .gateway, rttMs: gateway.rttMs, loss: ignoresPing ? nil : gateway.loss,
                              severity: ignoresPing ? .ok : Self.severity(gateway.loss)))
        }
        let losing = target.loss > 0
        if let hop = hops.flatMap({ Self.ispHop($0, targetLosing: losing) }) {
            // Loss at a middle hop the target doesn't share is a router rate-limiting replies
            // to traces, not loss on the path (RFC 4443 §2.4(f)).
            let loss = losing ? hop.loss : 0
            stops.append(Stop(kind: .isp, rttMs: hop.p95Ms, loss: loss, severity: Self.severity(loss), hop: hop))
        }
        stops.append(Stop(kind: .target, rttMs: target.rttMs, loss: target.loss,
                          severity: Self.severity(target.loss), label: label))
        self.stops = stops
    }

    public static func severity(_ loss: Double) -> Severity {
        loss >= 0.2 ? .crit : loss > 0 ? .warn : .ok
    }

    /// The first hop past the home network, short of the table's last row (the host, or the
    /// farthest TTL tried). While the target loses, the first from there on that loses too, so
    /// the stop shows where the loss starts rather than a clean edge router ahead of it.
    public static func ispHop(_ hops: [HopRow], targetLosing: Bool) -> HopRow? {
        let candidates = hops.dropLast()
        guard let first = candidates.firstIndex(where: { $0.addr.map { !isHome($0) } ?? false }) else { return nil }
        if targetLosing, let lossy = candidates[first...].first(where: { $0.addr != nil && $0.loss > 0 }) { return lossy }
        return candidates[first]
    }

    /// Private (RFC 1918, IPv6 unique local), link-local or loopback. CGNAT (100.64.0.0/10) is
    /// not: the ISP runs it.
    static func isHome(_ a: String) -> Bool {
        if a.contains(":") {
            let s = a.lowercased()
            if s == "::1" { return true }
            let first = s.split(separator: ":", omittingEmptySubsequences: false).first.flatMap { UInt16($0, radix: 16) } ?? 0
            return first & 0xFE00 == 0xFC00 || first & 0xFFC0 == 0xFE80
        }
        let o = a.split(separator: ".").compactMap { UInt8($0) }
        guard o.count == 4 else { return false }
        return o[0] == 10 || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 192 && o[1] == 168)
            || (o[0] == 169 && o[1] == 254) || o[0] == 127
    }
}
