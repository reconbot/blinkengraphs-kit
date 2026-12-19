import Testing
import BlinkengraphsCore

struct VerdictVector: Decodable {
    let input: VerdictInput
    let expected: [Finding]
}

@Test func verdictVectors() throws {
    for (name, v) in try Spec.vectors("verdict", as: VerdictVector.self) {
        // The rules vectors leave out each Finding's rule id; Settling's carry it.
        #expect(Verdict.evaluate(v.input).map(\.unruled) == v.expected, "\(name)")
    }
}

extension Finding {
    var unruled: Finding { Finding(domain: domain, severity: severity, headline: headline) }
}

@Test func everyFindingButAllClearNamesItsRule() throws {
    for (name, v) in try Spec.vectors("verdict", as: VerdictVector.self) {
        for f in Verdict.evaluate(v.input) {
            #expect((f.rule == nil) == (f == .allClear), "\(name): \(f.headline)")
        }
    }
}

@Test func aProbeThatSendsNothingIsAbsentNotLost() {
    // A denied Gateway Probe never reaches the Verdict, so healthy internet reads as clear.
    let input = VerdictInput(diagnostics: [
        .init(role: .icmpIP4, url: probe("icmp://1.1.1.1"), stat: .init(loss: 0, rttMs: 12, baselineMs: 12, jitterMs: 1)),
    ])
    #expect(Verdict.evaluate(input) == [Finding(domain: .clear, severity: .ok, headline: "All clear")])
}

@Test func anEmpty204IsNoPortal() {
    func signal(_ status: Int, _ bytes: Int) -> Bool {
        VerdictInput(diagnostics: [.init(role: .captivePortal, url: probe("http://cp.cloudflare.com/generate_204"),
                                         last: .init(httpStatus: status, bodyBytes: bytes))]).portalSignal
    }
    #expect(!signal(204, 0))
    #expect(signal(200, 0))
    #expect(signal(204, 12))
}
