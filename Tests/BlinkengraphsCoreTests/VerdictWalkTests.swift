import Testing
import BlinkengraphsCore

/// The step each rule's Finding fires.
private func check(_ rule: Rule) -> String {
    switch rule {
    case .offline: "Network connection"
    case .resuming, .checking: "Measuring"
    case .gatewayUnreachable: "Gateway reachable"
    case .lanUnstable: "Local network steady"
    case .captivePortal: "No sign-in page"
    case .ipv6Broken, .ipv4Broken: "IPv4 and IPv6 both work"
    case .internetUnreachable: "Internet reachable"
    case .icmpFiltered: "Ping not filtered"
    case .ispLoss: "ISP not losing packets"
    case .remoteLoss: "Every host answers"
    case .uploadSaturated: "Upload not saturated"
    case .dns: "DNS answers"
    case .cpuPinned: "CPU"
    case .memoryExhausted, .paging: "Memory"
    case .diskSaturated: "Disk"
    }
}

@Test func aStepFiresExactlyWhereTheVerdictFinds() throws {
    for (name, v) in try Spec.vectors("verdict", as: VerdictVector.self) {
        let fired = Verdict.walk(v.input).filter { $0.outcome == .fired }.map(\.check)
        let found = Verdict.evaluate(v.input).compactMap(\.rule).map(check)
        #expect(Set(fired) == Set(found), "\(name)")
        #expect(fired.count == Set(fired).count, "\(name): a rule walked twice")
    }
}

@Test func aHealthyNetworkWalksEveryRuleWithItsNumbers() {
    let input = VerdictInput(diagnostics: [
        .init(role: .gateway, url: probe("icmp://gateway"), stat: .init(loss: 0, rttMs: 2, baselineMs: 2, jitterMs: 0)),
        .init(role: .icmpIP4, url: probe("icmp://1.1.1.1"), stat: .init(loss: 0, rttMs: 12, baselineMs: 12, jitterMs: 1)),
        .init(role: .systemDNS, url: probe("dns://system"), stat: .init(loss: 0, rttMs: 20, baselineMs: 20, jitterMs: 1)),
        .init(role: .cpu, url: probe("cpu://"), last: .init(busy: 23)),
    ])
    let walk = Verdict.walk(input)
    #expect(walk.map(\.check) == [
        "Network connection", "Gateway reachable", "Local network steady", "No sign-in page",
        "IPv4 and IPv6 both work", "Internet reachable", "Ping not filtered", "ISP not losing packets",
        "Every host answers", "Upload not saturated", "DNS answers", "CPU", "Memory", "Disk",
    ])
    #expect(walk.allSatisfy { $0.outcome != .fired })
    #expect(walk[1].detail == "icmp://gateway 0% lost, best Internet 0%; both at 50% or more is a LAN fault")
    #expect(walk[1].reads.map(\.role) == [.gateway])
    #expect(walk[5].reads.map(\.role) == [.icmpIP4])
    #expect(walk[10].detail == "dns://system 0% lost, 20 ms; bad at 30% lost or over 250 ms")
    #expect(walk[11].detail == "23% busy; 90% or more is pinned")
    #expect(walk[11].reads.map(\.role) == [.cpu])
    #expect(walk[12].outcome == .skipped)
}

@Test func theWalkSaysHowItsStateWasReached() {
    let input = VerdictInput(diagnostics: [.init(role: .cpu, url: probe("cpu://"), last: .init(busy: 23))])
    func fired(_ s: VerdictState, evidence: Bool = false) -> [String] {
        Verdict.walk(input, state: s, evidence: evidence).filter { $0.outcome == .fired }.map(\.check)
    }
    #expect(fired(.offline("No network connection")) == ["Network connection"])
    #expect(fired(.paused) == ["Measuring"])
    #expect(fired(.checking) == ["Measuring"])
    #expect(fired(.judged).isEmpty)
    #expect(Verdict.walk(input, state: .off).isEmpty)
    #expect(Verdict.walk(input, state: .checking, evidence: false).map(\.check) == ["Network connection", "Measuring", "CPU", "Memory", "Disk"])
}
