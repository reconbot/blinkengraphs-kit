import Testing
import BlinkengraphsCore

// spec rules/history.md, "Graph ranges": what All draws before History is a week old.

private let key = HistoryKey(link: Link(interface: "en0", gateway: "192.168.5.1"), probe: probe("icmp://1.1.1.1"))
private let midnight = 1_800_057_600

/// Measured every 10 s from `start` until `now`.
private func history(from start: Int, to now: Int) throws -> History {
    var h = History(defaults: try Defaults.decode(Spec.file("defaults.json")))
    for at in stride(from: start, through: now, by: 10) {
        h.record(key, RawResult(at: at, rttMs: 20))
        if at % 300 == 0 { h.advance(now: at) }
    }
    h.advance(now: now)
    return h
}

private func all(_ h: History, now: Int) -> [GraphPoint] {
    Graph.points(.all, now: now, source: h.source(key), aggregate: .p95)
}

@Test(arguments: [(50, 1), (600, 3), (3000, 15), (3 * 3600, 300), (30 * 3600, 3600), (8 * 86_400, 86_400)])
func allDrawsAsTheShortestRangeThatReachesTheOldestData(age: Int, width: Int) throws {
    let start = midnight + 10 * 3600, now = start + age
    let points = all(try history(from: start, to: now), now: now)
    #expect(Set(points.map(\.width)) == [width])
    #expect(points.count > 1)
    #expect(points.first.map { $0.at <= start && start < $0.at + width } == true)
}

@Test func aNetworkJoinedJustBeforeMidnightIsNotADayOld() throws {
    // Its daily Row starts at midnight, 24 h before the first result.
    let start = midnight - 600, now = midnight + 3 * 3600
    let h = try history(from: start, to: now)
    #expect(h.source(key).oldest == start)
    #expect(all(h, now: now).first?.width == 300)
}

@Test func allWithNoDataDrawsNothing() throws {
    #expect(all(History(defaults: try Defaults.decode(Spec.file("defaults.json"))), now: midnight).isEmpty)
}
