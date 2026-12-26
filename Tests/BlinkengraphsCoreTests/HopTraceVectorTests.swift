import Testing
import BlinkengraphsCore

struct HopTraceVector: Decodable {
    let hop_window: Int
    let latency_window: Int
    let ticks: [[HopResult]]
    let expected: [HopRow]
}

@Test func hopTraceVectors() throws {
    for (name, v) in try Spec.vectors("hop-trace", as: HopTraceVector.self) {
        var trace = HopTrace(hopWindow: v.hop_window, latencyWindow: v.latency_window)
        for tick in v.ticks { trace.record(sweep: tick) }
        let table = trace.table
        #expect(table.count == v.expected.count, "\(name) row count")
        for (got, want) in zip(table, v.expected) {
            #expect(got.ttl == want.ttl && got.addr == want.addr && got.sent == want.sent, "\(name) ttl \(want.ttl)")
            #expect(close(got.loss, want.loss), "\(name) ttl \(want.ttl) loss")
            #expect(close(got.lastMs, want.lastMs), "\(name) ttl \(want.ttl) last")
            #expect(close(got.bestMs, want.bestMs), "\(name) ttl \(want.ttl) best")
            #expect(close(got.avgMs, want.avgMs), "\(name) ttl \(want.ttl) avg")
            #expect(close(got.p95Ms, want.p95Ms), "\(name) ttl \(want.ttl) p95")
            #expect(close(got.worstMs, want.worstMs), "\(name) ttl \(want.ttl) worst")
        }
    }
}

private struct HopLatencyVector: Decodable {
    struct Drawn: Decodable, Equatable { var ttl: Int; var rtts: [Double?] }
    let hop_window: Int
    let ticks: [[HopResult]]
    let expected: [Drawn]
}

/// spec rules/hop-trace.md, "Latency graph".
@Test func hopLatencyVectors() throws {
    for (name, v) in try Spec.vectors("hop-latency", as: HopLatencyVector.self) {
        var trace = HopTrace(hopWindow: v.hop_window, latencyWindow: 10)
        for tick in v.ticks { trace.record(sweep: tick) }
        #expect(trace.table.map { HopLatencyVector.Drawn(ttl: $0.ttl, rtts: $0.rtts) } == v.expected, "\(name)")
    }
}

@Test func theLatencyLineBreaksWhereAReplyIsMissing() {
    let runs = HopTrace.latencyRuns([nil, 5, 6, nil, 7])
    #expect(runs.map { $0.map(\.sweep) } == [[1, 2], [4]])
    #expect(runs.map { $0.map(\.ms) } == [[5, 6], [7]])
}

@Test func everyHopSharesOneLatencyScale() {
    func row(_ ttl: Int, _ rtts: [Double?]) -> HopRow {
        HopRow(ttl: ttl, addr: "10.0.0.\(ttl)", sent: 2, loss: 0, lastMs: nil, bestMs: nil, avgMs: nil, p95Ms: nil, worstMs: nil, rtts: rtts)
    }
    #expect(HopTrace.latencyTop([row(1, [2, nil]), row(2, [5, 38])]) == 50)
    #expect(HopTrace.latencyTop([]) == 1)
}

private struct HopDisplayVector: Decodable {
    struct Hop: Decodable { var ttl: Int; var addr: String? }
    struct Shown: Decodable, Equatable { var ttl: Int?; var from: Int?; var to: Int? }
    let hops: [Hop]
    let expected: [Shown]
}

/// spec rules/hop-trace.md, "Silent hops".
@Test func hopDisplayVectors() throws {
    for (name, v) in try Spec.vectors("hop-display", as: HopDisplayVector.self) {
        let rows = v.hops.map { HopRow(ttl: $0.ttl, addr: $0.addr, sent: 5, loss: 0, lastMs: nil, bestMs: nil, avgMs: nil, p95Ms: nil, worstMs: nil) }
        let shown = HopTrace.foldingSilentHops(rows).map { line -> HopDisplayVector.Shown in
            switch line {
            case .hop(let r): .init(ttl: r.ttl)
            case .silent(let t): .init(from: t.lowerBound, to: t.upperBound)
            }
        }
        #expect(shown == v.expected, "\(name)")
    }
}

@Test func aSweepIsItsProbesRound() {
    #expect(HopTrace.roundRTT([HopResult(ttl: 4, addr: "1.1.1.1", rttMs: 14, reached: true),
                               HopResult(ttl: 3, addr: "1.1.1.1", rttMs: 12, reached: true),
                               HopResult(ttl: 1, addr: "10.0.0.1", rttMs: 1, reached: false)]) == 12)
    #expect(HopTrace.roundRTT([HopResult(ttl: 1, addr: "10.0.0.1", rttMs: 1, reached: false)]) == nil)
}
