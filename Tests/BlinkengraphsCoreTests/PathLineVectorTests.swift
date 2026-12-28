import Testing
@testable import BlinkengraphsCore

private struct PathVector: Decodable {
    struct Stat: Decodable { var rtt_ms: Double?; var loss: Double }
    struct Hop: Decodable { var ttl: Int; var addr: String?; var loss: Double; var p95_ms: Double? }
    struct Stop: Decodable { var stop: String; var rtt_ms: Double?; var loss: Double?; var severity: String; var ttl: Int? }
    let gateway: Stat?
    let target: Stat
    let hops: [Hop]?
    let local: Bool?
    let expected: [Stop]
}

private struct PathInputsVector: Decodable {
    struct Listed: Decodable { var role: Role?; var url: Probe; var stat: PathVector.Stat? }
    struct Path: Decodable { var target: Probe; var stops: [PathVector.Stop] }
    let probes: [Listed]
    let hops: [String: [PathVector.Hop]]
    let expected: Path?
}

private func stats(_ s: PathVector.Stat) -> ProbeStats {
    ProbeStats(loss: s.loss, rttMs: s.rtt_ms, baselineMs: nil, jitterMs: nil)
}

private func rows(_ hops: [PathVector.Hop]) -> [HopRow] {
    hops.map {
        HopRow(ttl: $0.ttl, addr: $0.addr, sent: 10, loss: $0.loss, lastMs: $0.p95_ms, bestMs: $0.p95_ms,
               avgMs: $0.p95_ms, p95Ms: $0.p95_ms, worstMs: $0.p95_ms)
    }
}

private func expect(_ line: PathLine, _ expected: [PathVector.Stop], _ name: String) {
    #expect(line.stops.map(\.kind.rawValue) == expected.map(\.stop), "\(name) stops")
    for (got, want) in zip(line.stops, expected) {
        #expect(close(got.rttMs, want.rtt_ms), "\(name) \(want.stop) rtt")
        #expect(close(got.loss, want.loss), "\(name) \(want.stop) loss")
        #expect(got.severity.rawValue.lowercased() == want.severity, "\(name) \(want.stop) severity")
        #expect(got.hop?.ttl == want.ttl, "\(name) \(want.stop) ttl")
    }
}

/// spec rules/path.md
@Test func pathVectors() throws {
    for (name, v) in try Spec.vectors("path", as: PathVector.self) {
        expect(PathLine(gateway: v.gateway.map(stats), target: stats(v.target), hops: v.hops.map(rows), local: v.local ?? false), v.expected, name)
    }
}

/// spec rules/path.md, "Inputs". Each Probe's URL is its label, which names the target.
@Test func pathInputsVectors() throws {
    for (name, v) in try Spec.vectors("path-inputs", as: PathInputsVector.self) {
        var layout = ProbeLayout([])
        layout.entries = v.probes.enumerated().map { slot, p in
            .init(probe: p.url, label: p.url.url, role: p.role, family: nil, graphed: true, slot: slot)
        }
        let measured = v.probes.compactMap { p in p.stat.map { (p.url, stats($0)) } }
        let hops = Dictionary(uniqueKeysWithValues: v.probes.compactMap { p in v.hops[p.url.url].map { (p.url, rows($0)) } })
        let line = PathLine(layout: layout, stats: Dictionary(uniqueKeysWithValues: measured), hops: hops)
        #expect(line?.stops.last?.label == v.expected?.target.url, "\(name) target")
        if let line, let want = v.expected { expect(line, want.stops, name) }
    }
}

@Test func thePathFollowsDiagnosticsRoles() throws {
    let d = try Defaults.decode(Spec.file("defaults.json"))
    let layout = ProbeLayout(d.probeConfig.schedule(maxTimeoutMs: d.maxTimeoutMs))
    let role = { (r: Role) in layout.entries.first { $0.role == r }!.probe }
    let ok = ProbeStats(loss: 0, rttMs: 10, baselineMs: nil, jitterMs: nil)
    let hop = { (ttl: Int, addr: String) in
        HopRow(ttl: ttl, addr: addr, sent: 10, loss: 0, lastMs: 5, bestMs: 5, avgMs: 5, p95Ms: 5, worstMs: 5)
    }
    // icmp-ip4 has no stats on an IPv6-only path: the next Internet member is the target, and
    // the IPv6 trace, the only one with a table, gives the ISP stop.
    let line = PathLine(layout: layout, stats: [role(.gateway): ok, role(.icmpIP6): ok],
                        hops: [role(.traceIP6): [hop(1, "fe80::1"), hop(2, "2001:db8::1"), hop(3, "2606:4700:4700::1111")]])
    #expect(line?.stops.map(\.kind) == [.device, .gateway, .isp, .target])
    #expect(line?.stops.last?.label == layout.entries.first { $0.role == .icmpIP6 }?.label)
    #expect(PathLine(layout: layout, stats: [role(.gateway): ok], hops: [:]) == nil)
}
