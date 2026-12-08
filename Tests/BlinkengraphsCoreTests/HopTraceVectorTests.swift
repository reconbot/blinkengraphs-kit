import Testing
import BlinkengraphsCore

struct HopTraceVector: Decodable {
    let hop_window: Int
    let ticks: [[HopResult]]
    let expected: [HopRow]
}

@Test func hopTraceVectors() throws {
    for (name, v) in try Spec.vectors("hop-trace", as: HopTraceVector.self) {
        var trace = HopTrace(hopWindow: v.hop_window)
        for tick in v.ticks { for r in tick { trace.record(r) } }
        let table = trace.table
        #expect(table.count == v.expected.count, "\(name) row count")
        for (got, want) in zip(table, v.expected) {
            #expect(got.ttl == want.ttl && got.addr == want.addr && got.sent == want.sent, "\(name) ttl \(want.ttl)")
            #expect(close(got.loss, want.loss), "\(name) ttl \(want.ttl) loss")
            #expect(close(got.lastMs, want.lastMs), "\(name) ttl \(want.ttl) last")
            #expect(close(got.bestMs, want.bestMs), "\(name) ttl \(want.ttl) best")
            #expect(close(got.avgMs, want.avgMs), "\(name) ttl \(want.ttl) avg")
            #expect(close(got.worstMs, want.worstMs), "\(name) ttl \(want.ttl) worst")
        }
    }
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
        let rows = v.hops.map { HopRow(ttl: $0.ttl, addr: $0.addr, sent: 5, loss: 0, lastMs: nil, bestMs: nil, avgMs: nil, worstMs: nil) }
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
