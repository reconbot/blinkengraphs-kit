import Testing
@testable import BlinkengraphsCore

private struct StateVector: Decodable {
    struct Expected: Decodable {
        let state: String
        let verdict: [Finding]
    }
    struct Step: Decodable {
        let at: Double
        let diagnosticsOn: Bool?
        let paused: Bool?
        let offline: String?
        let link: String?
        let evidence: Bool?
        let firing: [Finding]?
        let expected: Expected
        enum CodingKeys: String, CodingKey {
            case at, diagnosticsOn = "diagnostics_on", paused, offline, link, evidence, firing, expected
        }
    }
    let sustainS: Double
    let holdS: Double
    let steps: [Step]
    enum CodingKeys: String, CodingKey { case sustainS = "sustain_s", holdS = "hold_s", steps }
}

private func name(_ s: VerdictState) -> String {
    switch s {
    case .off: "Off"
    case .paused: "Paused"
    case .offline: "Offline"
    case .checking: "Checking"
    case .judged: "Judged"
    }
}

@Test func verdictStateVectors() throws {
    for (file, v) in try Spec.vectors("verdict-state", as: StateVector.self) {
        var machine = VerdictMachine()
        var link = "wifi"
        for s in v.steps {
            link = s.link ?? link
            let shown = machine.run(at: s.at, .init(
                diagnosticsOn: s.diagnosticsOn ?? true, paused: s.paused ?? false, offline: s.offline,
                link: Link(interface: link, gateway: nil), evidence: s.evidence ?? false, firing: s.firing ?? []),
                timing: SettlingTiming(sustainS: v.sustainS, holdS: v.holdS))
            #expect(name(machine.state) == s.expected.state, "\(file) at \(s.at)")
            #expect(shown.map(\.unruled) == s.expected.verdict, "\(file) at \(s.at)")
        }
    }
}

/// Every sequence of three inputs from every kind: whatever happens, "All clear" needs evidence,
/// a usable path and no Pause, and never shares the Verdict with anything else.
@Test func noSequenceShowsAnImpossibleVerdict() {
    let wifi = Link(interface: "en0", gateway: "192.168.1.1"), cell = Link(interface: "pdp_ip0", gateway: nil)
    let fault = Finding(rule: .internetUnreachable, domain: .isp, severity: .crit, headline: "x")
    var inputs: [VerdictMachine.Input] = []
    for on in [true, false] { for paused in [true, false] { for offline in [nil, "No network connection"] {
        for link in [wifi, cell] { for evidence in [true, false] { for firing in [[], [fault]] {
            inputs.append(.init(diagnosticsOn: on, paused: paused, offline: offline, link: link, evidence: evidence, firing: firing))
        } } }
    } } }
    let timing = SettlingTiming(sustainS: 5, holdS: 15)
    for a in inputs { for b in inputs { for c in inputs {
        var m = VerdictMachine()
        for (i, input) in [a, b, c].enumerated() {
            let shown = m.run(at: Double(i) * 3, input, timing: timing)
            let measured = input.diagnosticsOn && !input.paused && input.offline == nil && input.evidence
            if shown.contains(.allClear) { #expect(measured && shown.count == 1 && m.state == .judged) }
            if shown.contains(where: { $0.rule == .resuming }) { #expect(input.paused && shown.count == 1) }
            if shown.contains(where: { $0.rule == .checking }) { #expect(!input.paused && input.offline == nil) }
            #expect(shown.isEmpty == !input.diagnosticsOn)
        }
    } } }
}
