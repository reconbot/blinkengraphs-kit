import Testing
import BlinkengraphsCore

private struct PathVector: Decodable {
    struct Stat: Decodable { var rtt_ms: Double?; var loss: Double }
    struct Hop: Decodable { var ttl: Int; var addr: String?; var loss: Double; var avg_ms: Double? }
    struct Stop: Decodable { var stop: String; var rtt_ms: Double?; var loss: Double?; var severity: String; var ttl: Int? }
    let gateway: Stat?
    let target: Stat
    let hops: [Hop]?
    let expected: [Stop]
}

/// spec rules/path.md
@Test func pathVectors() throws {
    for (name, v) in try Spec.vectors("path", as: PathVector.self) {
        let stat = { (s: PathVector.Stat) in ProbeStats(loss: s.loss, rttMs: s.rtt_ms, baselineMs: nil, jitterMs: nil) }
        let hops = v.hops?.map {
            HopRow(ttl: $0.ttl, addr: $0.addr, sent: 10, loss: $0.loss, lastMs: $0.avg_ms, bestMs: $0.avg_ms,
                   avgMs: $0.avg_ms, worstMs: $0.avg_ms)
        }
        let line = PathLine(gateway: v.gateway.map(stat), target: stat(v.target), hops: hops)
        #expect(line.stops.map(\.kind.rawValue) == v.expected.map(\.stop), "\(name) stops")
        for (got, want) in zip(line.stops, v.expected) {
            #expect(close(got.rttMs, want.rtt_ms), "\(name) \(want.stop) rtt")
            #expect(close(got.loss, want.loss), "\(name) \(want.stop) loss")
            #expect(got.severity.rawValue.lowercased() == want.severity, "\(name) \(want.stop) severity")
            #expect(got.hop?.ttl == want.ttl, "\(name) \(want.stop) ttl")
        }
    }
}

@Test func thePathFollowsDiagnosticsRoles() throws {
    let d = try Defaults.decode(Spec.file("defaults.json"))
    let layout = ProbeLayout(d.probeConfig.schedule(maxTimeoutMs: d.maxTimeoutMs))
    let role = { (r: Role) in layout.entries.first { $0.role == r }!.probe }
    let ok = ProbeStats(loss: 0, rttMs: 10, baselineMs: nil, jitterMs: nil)
    let hop = { (ttl: Int, addr: String) in
        HopRow(ttl: ttl, addr: addr, sent: 10, loss: 0, lastMs: 5, bestMs: 5, avgMs: 5, worstMs: 5)
    }
    // icmp-ip4 has no stats on an IPv6-only path: the next Internet member is the target, and
    // the IPv6 trace, the only one with a table, gives the ISP stop.
    let line = PathLine(layout: layout, stats: [role(.gateway): ok, role(.icmpIP6): ok],
                        hops: [role(.traceIP6): [hop(1, "fe80::1"), hop(2, "2001:db8::1"), hop(3, "2606:4700:4700::1111")]])
    #expect(line?.stops.map(\.kind) == [.device, .gateway, .isp, .target])
    #expect(line?.stops.last?.label == layout.entries.first { $0.role == .icmpIP6 }?.label)
    #expect(PathLine(layout: layout, stats: [role(.gateway): ok], hops: [:]) == nil)
}
