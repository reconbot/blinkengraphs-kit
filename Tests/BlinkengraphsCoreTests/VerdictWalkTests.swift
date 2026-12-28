import Testing
import BlinkengraphsCore

@Test func aStepFiresExactlyWhereTheVerdictFinds() throws {
    for (name, v) in try Spec.vectors("verdict", as: VerdictVector.self) {
        let walk = Verdict.walk(v.input)
        let fired = walk.filter { $0.outcome == .fired }
        let found = Verdict.evaluate(v.input).filter { $0.rule != nil }
        #expect(Set(fired.map(\.id)) == Set(found.compactMap(\.rule?.step)), "\(name)")
        #expect(fired.compactMap(\.finding).count == found.count && found.allSatisfy { f in fired.contains { $0.finding == f } }, "\(name)")
        #expect(walk.map(\.id) == RuleStep.ID.allCases, "\(name): the steps are fixed")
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
        "Measurements running", "Network connection", "Results to judge", "Gateway reachable", "Local network steady", "No sign-in page",
        "IPv4 and IPv6 both work", "Internet reachable", "Ping not filtered", "ISP not losing packets",
        "Every host answers", "Upload not saturated", "DNS answers", "CPU", "Memory", "Disk",
    ])
    #expect(walk.allSatisfy { $0.outcome != .fired })
    #expect(walk[3].detail == "icmp://gateway 0% lost, best Internet 0%; both at 50% or more is a LAN fault")
    #expect(walk[2].reads.map(\.role) == [.gateway, .icmpIP4])
    #expect(walk[3].reads.map(\.role) == [.gateway])
    #expect(walk[7].reads.map(\.role) == [.icmpIP4])
    #expect(walk[12].detail == "dns://system 0% lost, 20 ms; bad at 30% lost or over 250 ms")
    #expect(walk[13].detail == "23% busy; 90% or more is pinned")
    #expect(walk[13].reads.map(\.role) == [.cpu])
    #expect(walk[14].outcome == .skipped)
    // Nothing measured is never a pass: no Captive-portal, HTTPS or `net` result here.
    #expect(walk.filter { $0.outcome == .passed }.map(\.id)
        == [.measuring, .connection, .evidence, .gateway, .lan, .internet, .isp, .hosts, .dns, .cpu])
}

@Test func theWalkSaysHowItsStateWasReached() {
    let input = VerdictInput(diagnostics: [.init(role: .cpu, url: probe("cpu://"), last: .init(busy: 23))])
    func fired(_ s: VerdictState, evidence: Bool = false) -> [String] {
        Verdict.walk(input, state: s, evidence: evidence).filter { $0.outcome == .fired }.map(\.check)
    }
    #expect(fired(.offline("No network connection")) == ["Network connection"])
    #expect(fired(.paused) == ["Measurements running"])
    #expect(fired(.checking) == ["Results to judge"])
    #expect(fired(.judged).isEmpty)
    #expect(Verdict.walk(input, state: .off).isEmpty)
    // The machine's own steps are still checked; the network's aren't reached.
    let checking = Verdict.walk(input, state: .checking, evidence: false)
    #expect(checking.filter { $0.outcome == .unreached }.map(\.id)
        == [.gateway, .lan, .signIn, .families, .internet, .ping, .isp, .hosts, .upload, .dns])
    #expect(Verdict.walk(input, state: .paused, evidence: false).dropFirst().allSatisfy { $0.outcome == .unreached })
}

@Test func aFiringStepTakesItsExit() {
    func walk(gateway: Double, internet: Double) -> [RuleStep.ID: RuleStep.Outcome] {
        let steps = Verdict.walk(VerdictInput(diagnostics: [
            .init(role: .gateway, url: probe("icmp://gateway"), stat: .init(loss: gateway, rttMs: 2, baselineMs: 2, jitterMs: 0)),
            .init(role: .icmpIP4, url: probe("icmp://1.1.1.1"), stat: .init(loss: internet, rttMs: 12, baselineMs: 12, jitterMs: 1)),
            .init(role: .systemDNS, url: probe("dns://system"), stat: .init(loss: 0, rttMs: 20, baselineMs: 20, jitterMs: 1)),
        ]))
        return Dictionary(uniqueKeysWithValues: steps.map { ($0.id, $0.outcome) })
    }
    // Ends the walk.
    let lan = walk(gateway: 1, internet: 1)
    #expect(lan[.gateway] == .fired && lan[.lan] == .unreached && lan[.dns] == .unreached)
    // Skips to DNS.
    let isp = walk(gateway: 0, internet: 0.2)
    #expect(isp[.isp] == .fired && isp[.hosts] == .skipped && isp[.dns] == .passed)
    // Carries on.
    let unstable = walk(gateway: 0.1, internet: 0.06)
    #expect(unstable[.lan] == .fired && unstable[.internet] == .passed && unstable[.dns] == .passed)
    // Pings through the Gateway arrive.
    #expect(walk(gateway: 1, internet: 0)[.lan] == .passed)
}
