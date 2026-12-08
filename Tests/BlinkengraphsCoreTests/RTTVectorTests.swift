import BlinkengraphsCore
import Testing

private struct WholeMs: Decodable {
    struct Case: Decodable { var measured_ms: Double; var rtt_ms: Double }
    var cases: [Case]
}

@Test func rttVectors() throws {
    for (name, file) in try Spec.vectors("rtt", as: WholeMs.self) {
        for c in file.cases {
            #expect(RTT.recorded(c.measured_ms) == c.rtt_ms, "\(name): \(c.measured_ms)")
        }
    }
}

@Test func probeAndHopResultsAreRecordedInWholeMilliseconds() throws {
    var m = Measurements(defaults: try Defaults.decode(Spec.file("defaults.json")), settle: 0)
    let link = Link(interface: "en0", gateway: nil)
    _ = m.setPath(link: link, up: true, viaVPN: false)
    m.resume(at: 0)
    let icmp = probe("icmp://1.1.1.1"), trace = probe("trace://1.1.1.1")
    m.commit(.init(start: 1, end: 1.5, link: link, probe: icmp, outcome: .success(ms: 12.5)))
    #expect(m.history.raw[HistoryKey(link: link, probe: icmp)]?.first?.rttMs == 13)
    m.recordSweep([HopResult(ttl: 1, addr: "192.0.2.1", rttMs: 0.4, reached: true)], probe: trace, sentOn: link, start: 1, end: 1.5)
    #expect(m.snapshot(now: 2).hops[trace]?.first?.lastMs == 0)
}

@Test func displaysShowWholeMilliseconds() {
    #expect(RTT.display(0) == "< 1")
    #expect(RTT.display(0.49) == "< 1")
    #expect(RTT.display(0.5) == "1")
    #expect(RTT.display(1.25) == "1")
    #expect(RTT.display(12.5) == "13")
}
