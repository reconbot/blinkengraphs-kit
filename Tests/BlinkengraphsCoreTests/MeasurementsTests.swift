import Testing
import BlinkengraphsCore

private let gateway = probe("icmp://gateway")
private let cloudflare = probe("icmp://1.1.1.1")
private let portal = probe("http://cp.cloudflare.com/generate_204")
private let trace = probe("trace://1.1.1.1")
private let wifi = Link(interface: "en0", gateway: "192.168.1.1")
private let cell = Link(interface: "pdp_ip0", gateway: nil)
private let t0 = 1_800_000_000.0

/// Measuring since `t0`, settled by `t0 + 2`.
private func measurements(on link: Link = wifi) throws -> Measurements {
    var m = Measurements(defaults: try Defaults.decode(Spec.file("defaults.json")), settle: 2)
    m.setPath(link: link, up: true, viaVPN: false)
    m.resume(at: t0)
    return m
}

extension Measurements {
    /// One Round per Probe, all started together.
    @discardableResult
    fileprivate mutating func commit(at: Double, on link: Link = wifi, _ outcomes: [(Probe, Outcome)]) -> Bool {
        outcomes.map { commit(Round(start: at + 0.2, end: at + 0.6, link: link, probe: $0.0, outcome: $0.1)) }.allSatisfy { $0 }
    }
}

extension Measurements {
    /// The snapshot once what fires at `now` has fired long enough to show.
    fileprivate mutating func settled(now: Double) -> Snapshot {
        judgeSettled(now: now)
        return snapshot(now: now)
    }
}

@Test func resultsBelongToTheLinkTheyWereSentOn() throws {
    var m = try measurements()
    m.setPath(link: cell, up: true, viaVPN: false)
    // Sent on Wi-Fi before the switch, answered after it.
    let r1 = m.commit(at: t0 + 3, on: wifi, [(cloudflare, .failure)])
    #expect(r1)
    #expect(m.snapshot(now: t0 + 4).stats[cloudflare] == nil)
    m.setPath(link: wifi, up: true, viaVPN: false)
    #expect(m.snapshot(now: t0 + 4).stats[cloudflare]?.loss == 1)
}

@Test func aProbeThatSendsNothingIsNotALossAndClearsOnAResultOrLinkChange() throws {
    var m = try measurements()
    m.commit(at: t0 + 3, [(gateway, .notSent(.denied))])
    #expect(m.snapshot(now: t0 + 4).notSent == [gateway: .denied])
    #expect(m.snapshot(now: t0 + 4).stats[gateway] == nil)
    m.commit(at: t0 + 4, [(gateway, .success(ms: 3))])
    #expect(m.snapshot(now: t0 + 5).notSent.isEmpty)
    m.commit(at: t0 + 5, [(gateway, .notSent(.unresolved))])
    let r2 = m.setPath(link: cell, up: true, viaVPN: false)
    #expect(r2)
    #expect(m.snapshot(now: t0 + 6).notSent.isEmpty)
}

@Test func unreachableRecordsNothing() throws {
    var m = try measurements()
    m.commit(at: t0 + 3, [(cloudflare, .notSent(.unreachable))])
    #expect(m.snapshot(now: t0 + 4).stats.isEmpty)
}

@Test func aRoundCutByAPauseRecordsNothing() throws {
    var m = try measurements()
    // Started before the app left, ended after: nothing, not a loss.
    m.pause(at: t0 + 10.5)
    let r3 = m.commit(.init(start: t0 + 10.2, end: t0 + 11.2, link: wifi, probe: cloudflare, outcome: .failure))
    #expect(!r3)
    m.resume(at: t0 + 100)
    // Inside the settle time: still Paused.
    let r4 = m.commit(at: t0 + 101, [(cloudflare, .success(ms: 9))])
    #expect(!r4)
    let r5 = m.commit(at: t0 + 102, [(cloudflare, .success(ms: 9))])
    #expect(r5)
    #expect(m.history.pauses.last == Pause(begin: t0 + 10.5, end: t0 + 102))
}

@Test func resumingEndsWithThePauseAndNeverStandsBesideResults() throws {
    var m = try measurements()
    m.commit(at: t0 + 3, [(gateway, .success(ms: 3)), (cloudflare, .success(ms: 12))])
    m.pause(at: t0 + 10)
    #expect(m.snapshot(now: t0 + 11).findings.map(\.headline) == ["Resuming measurements"])
    m.resume(at: t0 + 600)
    #expect(m.snapshot(now: t0 + 601).state == .paused)
    m.judge(now: t0 + 601, clock: 601)
    m.judge(now: t0 + 602, clock: 602)
    #expect(m.snapshot(now: t0 + 602).state == .checking)
    m.commit(at: t0 + 603, [(cloudflare, .success(ms: 12))])
    m.judge(now: t0 + 604, clock: 604)
    #expect(m.snapshot(now: t0 + 604).findings == [.allClear])
}

@Test func nothingMeasuredIsNeverAllClear() throws {
    // Before measuring starts, as while History loads at launch.
    let unstarted = Measurements(defaults: try Defaults.decode(Spec.file("defaults.json")), settle: 2)
    #expect(unstarted.snapshot(now: t0).state == .paused)
    var m = try measurements()
    #expect(m.history.pauses == [Pause(begin: t0, end: t0 + 2)])
    #expect(m.snapshot(now: t0 + 1).state == .paused)
    for s in 2...120 {
        m.commit(at: t0 + Double(s), [(cloudflare, .notSent(.unreachable))])
        m.judge(now: t0 + Double(s) + 0.9, clock: Double(s))
        #expect(m.snapshot(now: t0 + Double(s) + 0.9).findings.map(\.headline) == ["Checking the network"])
    }
}

@Test func aNewLinkIsCheckedBeforeItIsClear() throws {
    var m = try measurements()
    m.commit(at: t0 + 40, [(cloudflare, .success(ms: 12))])
    m.judge(now: t0 + 41, clock: 41)
    #expect(m.snapshot(now: t0 + 41).findings == [.allClear])
    m.setPath(link: cell, up: true, viaVPN: false, at: t0 + 41.5)
    // At once, before the rules run again.
    #expect(m.snapshot(now: t0 + 41.5).state == .checking)
    m.judge(now: t0 + 42, clock: 42)
    m.commit(at: t0 + 43, on: cell, [(cloudflare, .success(ms: 40))])
    m.judge(now: t0 + 44, clock: 44)
    #expect(m.snapshot(now: t0 + 44).findings == [.allClear])
}

@Test func resultsFromBeforeAnOutageOrAPauseAreNoEvidence() throws {
    var m = try measurements()
    m.commit(at: t0 + 3, [(cloudflare, .success(ms: 12))])
    m.setPath(link: wifi, up: false, viaVPN: false, at: t0 + 5)
    #expect(m.snapshot(now: t0 + 5).findings.map(\.headline) == ["No network connection"])
    m.setPath(link: wifi, up: true, viaVPN: false, at: t0 + 8)
    #expect(m.snapshot(now: t0 + 9).state == .checking)
    m.commit(at: t0 + 9, [(cloudflare, .success(ms: 12))])
    #expect(m.snapshot(now: t0 + 10).findings == [.allClear])
    m.pause(at: t0 + 11)
    m.resume(at: t0 + 12)
    #expect(m.snapshot(now: t0 + 14.5).state == .checking)
}

@Test func totalLossAfterAResumeNeverReadsAllClear() throws {
    var m = try measurements()
    var headlines: [String] = []
    for s in 2...10 {
        m.commit(at: t0 + Double(s), [(gateway, .success(ms: 3)), (cloudflare, .failure)])
        m.judge(now: t0 + Double(s) + 0.9, clock: Double(s))
        headlines.append(m.snapshot(now: t0 + Double(s) + 0.9).findings[0].headline)
    }
    #expect(Set(headlines.prefix(5)) == ["Checking the network"])
    #expect(headlines.last == "Gateway OK, internet unreachable: ISP or WAN problem")
}

@Test func withNoGatewayOrInternetMemberOnThereIsNothingToWaitFor() throws {
    var m = try measurements()
    m.setConfig(try Defaults.decode(Spec.file("defaults.json")).probeConfig, supports: { $0.scheme.isLocal })
    #expect(m.snapshot(now: t0 + 3).findings == [.allClear])
}

@Test func aKillLeavesAPauseFromTheNewestRecordToTheSettledLaunch() throws {
    var first = try measurements()
    first.commit(at: t0 + 37, [(cloudflare, .success(ms: 9))])
    var m = Measurements(defaults: try Defaults.decode(Spec.file("defaults.json")), settle: 2)
    m.restore(first.history, launch: t0 + 400.5)
    m.resume(at: t0 + 400.5)
    #expect(m.history.pauses.last == Pause(begin: t0 + 38, end: t0 + 402.5))
}

@Test func theVerdictSeesPathAndCaptivePortal() throws {
    var m = try measurements()
    m.commit(at: t0 + 3, [(gateway, .success(ms: 3)), (cloudflare, .failure),
                          (portal, .success(ms: 40, details: .init(httpStatus: 302, bodyBytes: 1520)))])
    #expect(m.settled(now: t0 + 4).findings.first?.domain == .captivePortal)
    #expect(m.snapshot(now: t0 + 4).captivePortal)
    // A later empty 204 clears it.
    m.commit(at: t0 + 4, [(portal, .success(ms: 40, details: .init(httpStatus: 204, bodyBytes: 0)))])
    #expect(!m.snapshot(now: t0 + 5).captivePortal)
    // A result from a Link we've left says nothing about this one.
    m.setPath(link: cell, up: true, viaVPN: false)
    m.commit(at: t0 + 5, on: wifi, [(portal, .success(ms: 40, details: .init(httpStatus: 302, bodyBytes: 9)))])
    #expect(m.snapshot(now: t0 + 6).captivePortal == false)
    m.setPath(link: cell, up: true, viaVPN: false, viaMissing: "Ethernet")
    #expect(m.snapshot(now: t0 + 6).findings.first?.headline == "Ethernet not connected")
    m.setPath(link: cell, up: false, viaVPN: false)
    #expect(m.snapshot(now: t0 + 6).findings.first?.domain == .offline)
}

@Test func withDiagnosticsOffThereIsNoVerdict() throws {
    var m = try measurements()
    var config = try Defaults.decode(Spec.file("defaults.json")).probeConfig
    config.diagnostics.enabled = false
    config.groups[0].probes = [ProbeEntry(url: cloudflare)]
    m.setConfig(config)
    m.commit(at: t0 + 3, [(cloudflare, .failure), (gateway, .failure)])
    let s = m.snapshot(now: t0 + 4)
    #expect(s.diagnosticsOff && s.findings.isEmpty)
    // The group's own Probe still runs and shows; the member that is off does not.
    #expect(Array(s.stats.keys) == [cloudflare])
}

@Test func theLocalRulesReadEachMembersLastRead() throws {
    var m = try measurements()
    m.setLast(.init(busy: 97), of: probe("cpu://"))
    m.setLast(.init(down: 10, up: 9_000_000), of: probe("net://auto"))
    m.setUploadPeak(10_000_000)
    #expect(m.settled(now: t0 + 3).findings.contains { $0.headline == "CPU pinned at 97%" })
    // A local Probe's last read outlives a Link change.
    m.setPath(link: cell, up: true, viaVPN: false)
    #expect(m.snapshot(now: t0 + 3).findings.contains { $0.domain == .localLoad })
}

@Test func aSlowProbesWindowIsThreeOfItsRounds() throws {
    var m = try measurements()
    // The Captive-portal member runs every 60 s: 100 s later its result still has stats.
    m.commit(at: t0 + 3, [(portal, .success(ms: 40, details: .init(httpStatus: 204, bodyBytes: 0))), (cloudflare, .success(ms: 9))])
    let s = m.snapshot(now: t0 + 103)
    #expect(s.stats[portal]?.rttMs == 40)
    #expect(s.stats[cloudflare] == nil)
}

@Test func publicAddressIsDroppedOnALinkChange() throws {
    var m = try measurements()
    m.setPublicAddress(PublicAddressReading(state: .none), family: .ipv4, lookedUpOn: wifi)
    #expect(m.snapshot(now: t0).publicAddress.count == 1)
    m.setPath(link: cell, up: true, viaVPN: false)
    #expect(m.snapshot(now: t0).publicAddress.isEmpty)
    m.setPublicAddress(PublicAddressReading(state: .none), family: .ipv4, lookedUpOn: wifi)
    #expect(m.snapshot(now: t0).publicAddress.isEmpty)
}

@Test func hopTracesArePerLinkAndRecordedInAnyOrder() throws {
    var m = try measurements()
    let ttls = m.sweepTTLs(trace, at: 0)
    #expect(ttls.first == 1)
    // Arrival order: the host answers at TTL 3, and again past it at TTL 5.
    m.recordSweep([HopResult(ttl: 1, addr: "192.168.1.1", rttMs: 2, reached: false),
                   HopResult(ttl: 3, addr: "1.1.1.1", rttMs: 12, reached: true),
                   HopResult(ttl: 5, addr: "1.1.1.1", rttMs: 14, reached: true),
                   HopResult(ttl: 2, addr: nil, rttMs: nil, reached: false)],
                  probe: trace, sentOn: wifi, start: t0 + 3, end: t0 + 3.5)
    #expect(m.snapshot(now: t0 + 4).hops[trace]?.map(\.ttl) == [1, 2, 3])
    // The sweep is the trace Probe's Round: the host's RTT, at the path's end.
    #expect(m.snapshot(now: t0 + 4).stats[trace]?.rttMs == 12)
    m.setPath(link: cell, up: true, viaVPN: false)
    #expect(m.snapshot(now: t0 + 4).hops.isEmpty)
    m.setPath(link: wifi, up: true, viaVPN: false)
    #expect(m.snapshot(now: t0 + 4).hops[trace]?.count == 3)
}

@Test func aSweepTheHostDoesntAnswerIsAFailureAndOneNotSentRecordsNothing() throws {
    var m = try measurements()
    m.recordSweep([HopResult(ttl: 1, addr: "192.168.1.1", rttMs: 2, reached: false),
                   HopResult(ttl: 2, addr: nil, rttMs: nil, reached: false)], probe: trace, sentOn: wifi, start: t0 + 3, end: t0 + 3.5)
    #expect(m.snapshot(now: t0 + 4).stats[trace]?.loss == 1)
    m.recordSweep([], probe: trace, sentOn: wifi, start: t0 + 4, end: t0 + 4.5)
    #expect(m.snapshot(now: t0 + 5).stats[trace]?.loss == 1)
    #expect(m.snapshot(now: t0 + 5).notSent[trace] == .unreachable)
}

private let vpn = Link(interface: "utun4", gateway: nil)

@Test func eachActiveLinkIsJudgedOnItsOwnProbes() throws {
    var m = try measurements()
    m.setActiveLinks([wifi, cell])
    m.commit(at: t0 + 3, on: wifi, [(gateway, .success(ms: 3)), (cloudflare, .failure)])
    m.commit(at: t0 + 3, on: cell, [(cloudflare, .success(ms: 40))])
    let s = m.settled(now: t0 + 4)
    #expect(s.links.map(\.link) == [wifi, cell])
    #expect(s.links[0].findings.first?.domain == .isp)
    #expect(s.links[1].stats[cloudflare]?.rttMs == 40)
    #expect(s.links[1].findings.first?.domain == .clear)
}

@Test func theWalkNamesItsProbesBeforeTheirFirstResult() throws {
    var m = try measurements()
    let s = m.settled(now: t0 + 4)
    #expect(s.state == .checking)
    let evidence = try #require(s.walk.first { $0.id == .evidence })
    #expect(evidence.outcome == .fired)
    #expect(evidence.reads.first?.probe == gateway && evidence.reads.contains { $0.probe == cloudflare })
}

@Test func anotherLinkIsntAllClearWithoutAGatewayOrInternetResult() throws {
    var m = try measurements()
    m.setActiveLinks([wifi, cell])
    m.commit(at: t0 + 3, on: wifi, [(gateway, .success(ms: 3))])
    m.commit(at: t0 + 3, on: cell, [(probe("dns://system"), .success(ms: 20))])
    #expect(m.settled(now: t0 + 4).links[1].findings.map(\.domain) == [.checking])
    m.pause(at: t0 + 5)
    #expect(m.snapshot(now: t0 + 6).links.map { $0.findings.map(\.domain) } == [[.paused], [.paused]])
}

@Test func underAVpnTheVerdictTakesTheGatewayOfTheLinkCarryingIt() throws {
    var m = try measurements(on: vpn)
    m.setPath(link: vpn, up: true, viaVPN: true)
    m.setActiveLinks([vpn, wifi])
    m.commit(at: t0 + 3, on: wifi, [(gateway, .failure)])
    m.commit(at: t0 + 3, on: vpn, [(cloudflare, .failure)])
    // Gateway and Internet both down: the LAN, not the tunnel.
    #expect(m.settled(now: t0 + 4).findings.first?.headline == "Gateway unreachable: Wi-Fi or LAN problem")
}

@Test func theVerdictShowsAFaultOnlyOnceItSustainsAndKeepsItAsAnEpisode() throws {
    var m = try measurements()
    m.setLast(ProbeDetails(busy: 95), of: probe("cpu://"))
    func second(_ s: Int) {
        let t = t0 + Double(s)
        m.commit(at: t, [(gateway, .success(ms: 3)), (cloudflare, .success(ms: 12))])
        m.judge(now: t + 0.9, clock: Double(s))
    }
    for s in 3...7 { second(s) }
    #expect(m.snapshot(now: t0 + 7.9).findings.map(\.rule) == [nil])
    // Fired since 3; sustain_s is 5.
    second(8)
    #expect(m.snapshot(now: t0 + 8.9).findings.map(\.rule) == [.cpuPinned])
    #expect(m.episodes.list.map(\.rule) == [.cpuPinned])
    #expect(m.episodes.list.first?.open == true)

    m.pause(at: t0 + 9.5)
    m.judge(now: t0 + 10, clock: 10)
    #expect(m.episodes.list.map(\.open) == [false])
}

@Test func aLocalSeriesIsRecordedUnderTheLocalLinkOutsideAPause() throws {
    var m = try measurements()
    let net = probe("net://auto")
    // #expect can't call a mutating method, so each result is taken first.
    let recorded = m.recordLocal(net, series: "down", value: 1_250_000.5, at: t0 + 3)
    let notItsSeries = m.recordLocal(net, series: "latency", value: 1, at: t0 + 3)
    let notLocal = m.recordLocal(cloudflare, series: "latency", value: 1, at: t0 + 3)
    // The launch Pause runs to t0 + 2.
    let paused = m.recordLocal(net, series: "down", value: 1, at: t0 + 1)
    #expect(recorded && !notItsSeries && !notLocal && !paused)
    // Under Link.local, not the current Link, so changing networks keeps one series.
    let key = HistoryKey(link: .local, probe: net, series: "down")
    #expect(m.history.results(key, after: Int(t0), through: Int(t0) + 10).map(\.rttMs) == [1_250_000.5])
}

// MARK: - Probes set to an adapter (spec rules/probe.md, "via")

private let cellTrace = probe("trace://1.1.1.1?via=Cellular")

private func hop(_ ms: Double) -> [HopResult] { [HopResult(ttl: 1, addr: "1.1.1.1", rttMs: ms, reached: true)] }

/// On Wi-Fi, with the trace also set to Cellular and both swept once.
private func tracedOnBoth() throws -> Measurements {
    var m = try measurements()
    var config = try Defaults.decode(Spec.file("defaults.json")).probeConfig
    config.groups[0].probes = [ProbeEntry(url: cellTrace)]
    m.setConfig(config)
    m.setAdapters(["Wi-Fi": wifi, "Cellular": cell])
    m.recordSweep(hop(10), probe: trace, sentOn: wifi, start: t0 + 3, end: t0 + 3.1)
    m.recordSweep(hop(40), probe: cellTrace, sentOn: cell, start: t0 + 3, end: t0 + 3.1)
    return m
}

@Test func aHopTraceSetToAnAdapterHasItsOwnTableWhicheverLinkIsFollowed() throws {
    var m = try tracedOnBoth()
    var s = m.snapshot(now: t0 + 4)
    #expect(s.hops[trace]?.first?.lastMs == 10)
    #expect(s.hops[cellTrace]?.first?.lastMs == 40)
    #expect(s.stats[cellTrace]?.rttMs == 40)
    #expect(m.link(of: cellTrace) == cell)

    // The default route moves to another Wi-Fi: the trace on Cellular carries on.
    let cafe = Link(interface: "en0", gateway: "10.0.0.1")
    m.setPath(link: cafe, up: true, viaVPN: false)
    m.setAdapters(["Wi-Fi": cafe, "Cellular": cell])
    s = m.snapshot(now: t0 + 4)
    #expect(s.hops[trace] == nil)
    #expect(s.hops[cellTrace]?.first?.lastMs == 40)
}

@Test func aProbeWhoseAdapterIsNotUpSaysSoAndNeverShowsAnotherLink() throws {
    var m = try tracedOnBoth()
    m.setAdapters(["Wi-Fi": wifi])
    #expect(m.link(of: cellTrace) == nil)
    m.commit(at: t0 + 4, on: wifi, [(cellTrace, .notSent(.unreachable))])
    var s = m.snapshot(now: t0 + 5)
    #expect(s.hops[cellTrace] == nil && s.stats[cellTrace] == nil)
    #expect(s.notSent[cellTrace] == .unreachable)
    #expect(s.hops[trace] != nil)

    m.setAdapters(["Wi-Fi": wifi, "Cellular": cell])
    s = m.snapshot(now: t0 + 5)
    #expect(s.notSent[cellTrace] == nil, "it may send again")
    #expect(s.hops[cellTrace] != nil)
}

@Test func anotherLinksStateLeavesOutProbesSetElsewhere() throws {
    var m = try tracedOnBoth()
    m.setActiveLinks([wifi, cell])
    m.commit(at: t0 + 3, on: cell, [(cloudflare, .success(ms: 50))])
    let links = m.snapshot(now: t0 + 4).links
    #expect(links.count == 2)
    #expect(links[1].stats[cloudflare]?.rttMs == 50)
    #expect(links[1].stats[trace] == nil)
}
