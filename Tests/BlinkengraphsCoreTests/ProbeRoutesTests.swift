@testable import BlinkengraphsCore
import Testing

private let wifiLink = Link(interface: "en0", gateway: "192.168.1.1")
private let cellLink = Link(interface: "pdp_ip0", gateway: nil)
private let wiredLink = Link(interface: "en5", gateway: "10.0.0.1")

private let onWifi = RoutePath(link: wifiLink, interfaceName: "en0", gateway: "192.168.1.1", ipv4: true, ipv6: true)
private let onCell = RoutePath(link: cellLink, interfaceName: "pdp_ip0", ipv4: true, ipv6: true)
private let offline = RoutePath(satisfied: false)

private let wifi = LinkPath(kind: .wifi, link: wifiLink, index: 4, gateway: "192.168.1.1", ipv4: true, ipv6: true)
private let cell = LinkPath(kind: .cellular, link: cellLink, index: 9, gateway: nil, ipv4: true, ipv6: true)
private let wired = LinkPath(kind: .wired, link: wiredLink, index: 7, gateway: "10.0.0.1", ipv4: true, ipv6: false)

private func probe(_ url: String) -> ScheduledProbe {
    ScheduledProbe(probe: Probe(url)!, intervalMs: 1000, timeoutMs: 1000, label: url, graph: [], meter: [])
}

/// Measuring since 100, with everything up settled from 101.
private func routes(_ route: RoutePath, _ links: [LinkPath] = [], via: String = "auto") -> ProbeRoutes {
    var r = ProbeRoutes(via: via)
    r.start(at: 100)
    for l in links { r.report(l.kind, l, at: 100) }
    r.report(route, at: 100)
    return r
}

/// "address on interface" for each send, interface 0 being unbound.
private func sent(_ r: ProbeRoutes, _ urls: String..., at: Double, measures: (LinkKind) -> Bool = { _ in true }) -> [String] {
    r.round(urls.map(probe), at: at, measures: measures, name: { _ in .unknown }).sends.map { "\($0.address) on \($0.leg.interface)" }
}

private func reasons(_ r: ProbeRoutes, _ url: String, at: Double, name: ProbeRoutes.Name = .unknown) -> [Measurements.NotSent] {
    r.round([probe(url)], at: at, measures: { _ in true }, name: { _ in name }).silent.map(\.why)
}

// MARK: - via

/// spec rules/probe.md, "via": an adapter name stays on that adapter whichever carries the default
/// route. rules/history.md, "Link settle": every other Link goes on measuring.
@Test func aProbeSetToAnAdapterGoesOnWhileTheDefaultRouteSettles() {
    var r = routes(onWifi, [wifi, cell])
    r.report(onCell, at: 200)
    #expect(sent(r, "icmp://1.1.1.1?via=Wi-Fi", at: 200.5) == ["1.1.1.1 on 4"])
    #expect(sent(r, "trace://1.1.1.1?via=Wi-Fi", at: 200.5) == ["1.1.1.1 on 4"])
}

@Test func aProbeSetToAnAdapterGoesOnWithNoDefaultRoute() {
    var r = routes(onWifi, [wifi])
    r.report(offline, at: 200)
    #expect(sent(r, "icmp://1.1.1.1", "icmp://1.1.1.1?via=Wi-Fi", at: 210) == ["1.1.1.1 on 4"])
}

@Test func aProbeSetToAnAdapterRunsThereAloneWhateverTheAppMeasures() {
    let r = routes(onWifi, [wifi, cell])
    #expect(sent(r, "icmp://1.1.1.1?via=Cellular", at: 102, measures: { _ in false }) == ["1.1.1.1 on 9"])
}

@Test func aProbeWhoseAdapterIsntUpSendsNothingAndSaysSo() {
    let r = routes(onWifi, [wifi])
    #expect(sent(r, "icmp://1.1.1.1?via=Ethernet", at: 102).isEmpty)
    #expect(reasons(r, "icmp://1.1.1.1?via=Ethernet", at: 102) == [.unreachable])
}

/// Each kind has its own watcher, so its report can come just after the default route's.
@Test func anAdapterNotYetReportedIsntCalledMissing() {
    let r = routes(onWifi)
    #expect(reasons(r, "icmp://1.1.1.1?via=Wi-Fi", at: 100.5).isEmpty)
    #expect(r.settling([probe("icmp://1.1.1.1?via=Wi-Fi")], at: 100.5))
}

// MARK: - Automatic

@Test func anOrdinaryProbeAlsoRunsOnEachOtherLinkTheAppMeasures() {
    let r = routes(onWifi, [wifi, cell, wired])
    #expect(sent(r, "icmp://1.1.1.1", at: 102) == ["1.1.1.1 on 0", "1.1.1.1 on 7", "1.1.1.1 on 9"])
    #expect(sent(r, "icmp://1.1.1.1", at: 102, measures: { $0 != .cellular }) == ["1.1.1.1 on 0", "1.1.1.1 on 7"])
    #expect(sent(r, "trace://1.1.1.1", at: 102) == ["1.1.1.1 on 0"])
    #expect(r.links(at: 102, measures: { _ in true }) == [wifiLink, wiredLink, cellLink])
}

@Test func theOtherLinksGoOnWhileTheDefaultRouteSettles() {
    var r = routes(onWifi, [wifi, wired])
    r.report(onCell, at: 200)
    #expect(sent(r, "icmp://1.1.1.1", at: 200.5) == ["1.1.1.1 on 4", "1.1.1.1 on 7"])
}

@Test func anOrdinaryProbeSendsNothingWithNoDefaultRoute() {
    let r = routes(offline, [wifi])
    #expect(sent(r, "icmp://1.1.1.1", at: 102).isEmpty)
    #expect(!r.settling([probe("icmp://1.1.1.1")], at: 102))
}

@Test func nothingRunsUntilTheDefaultRouteIsReported() {
    var r = ProbeRoutes()
    r.start(at: 100)
    r.report(.wifi, wifi, at: 100)
    #expect(sent(r, "icmp://1.1.1.1", "icmp://1.1.1.1?via=Wi-Fi", at: 105).isEmpty)
    #expect(r.settling([probe("icmp://1.1.1.1")], at: 105))
}

// MARK: - Addresses

@Test func aGatewayProbeGoesToItsLinksOwnGateway() {
    let r = routes(onWifi, [wifi, cell, wired])
    // Cellular has no Gateway, so it isn't sent there.
    #expect(sent(r, "icmp://gateway", at: 102) == ["192.168.1.1 on 0", "10.0.0.1 on 7"])
}

@Test func anAddressNeedsItsFamilyOnTheLink() {
    let r = routes(onWifi, [wired])
    #expect(reasons(r, "icmp://[2606:4700:4700::1111]?via=Ethernet", at: 102) == [.unreachable])
    // IPv4 on an IPv6-only Link may be translated (464XLAT), so it is tried.
    let v6 = routes(RoutePath(link: cellLink, interfaceName: "pdp_ip0", ipv6: true))
    #expect(sent(v6, "icmp://1.1.1.1", at: 102) == ["1.1.1.1 on 0"])
}

@Test func aNameWaitsForItsLookupAndSaysWhenItDoesntResolve() {
    let r = routes(onWifi)
    #expect(reasons(r, "icmp://example.com", at: 102).isEmpty)
    #expect(reasons(r, "icmp://example.com", at: 102, name: .unresolved) == [.unresolved])
    let found = r.round([probe("icmp://example.com")], at: 102, measures: { _ in true }, name: { _ in .found("192.0.2.7") })
    #expect(found.sends.map(\.address) == ["192.0.2.7"])
}

@Test func anAddressTheTunnelDoesntCarryIsSkippedOnItAlone() {
    let vpn = RoutePath(link: Link(interface: "utun3", gateway: nil), interfaceName: "utun3", ipv4: true, vpn: true)
    let r = routes(vpn, [wifi])
    let round = r.round([probe("icmp://1.1.1.1")], at: 102, measures: { _ in true }, name: { _ in .unknown }, tunnelCarries: { _ in false })
    #expect(round.sends.map(\.leg.link) == [wifiLink])
    #expect(round.silent.isEmpty)
}

// MARK: - Diagnostics' via

@Test func diagnosticsFollowsTheAdapterItsViaPins() {
    let r = routes(onWifi, [wifi, wired], via: "Ethernet")
    #expect(r.followed.link == wiredLink)
    #expect(r.missing == nil)
    #expect(r.links(at: 102, measures: { _ in true }) == [wiredLink])
}

@Test func aPinnedAdapterThatIsntUpIsMissingUnlessNothingIs() {
    var r = routes(onWifi, [wifi], via: "Ethernet")
    #expect(!r.followed.satisfied)
    #expect(r.missing == "Ethernet")
    r.report(offline, at: 200)
    #expect(r.missing == nil)
}

// MARK: - A path that changes under a Round

@Test func aRoundThePathChangedUnderDoesntStand() throws {
    var r = routes(onWifi, [wifi, cell])
    let legs = r.legs(of: Probe("icmp://1.1.1.1")!, at: 102, measures: { _ in true })
    let onDefault = try #require(legs.first), onCellular = try #require(legs.last)
    #expect(r.stands(onDefault, at: 103))
    // Away and settled again before the Round ended.
    r.report(onCell, at: 103)
    #expect(!r.stands(onDefault, at: 105))
    #expect(r.stands(onCellular, at: 105))
}

@Test func aRoundBegunBeforeTheChangeSendsNothingOnTheNewPath() {
    var r = routes(onWifi)
    r.report(onCell, at: 200)
    // Its name lookup outlasted the change.
    #expect(sent(r, "icmp://1.1.1.1", at: 199.9).isEmpty)
}

// MARK: - Stopping

@Test func aRestartForNewSettingsKeepsWhatTheWatchersSaid() {
    var r = routes(onWifi, [wifi, cell])
    r.via = "Cellular"
    r.stop(keepingPaths: true)
    r.start(at: 200)
    #expect(r.followed.link == cellLink)
    #expect(sent(r, "icmp://1.1.1.1?via=Cellular", at: 201) == ["1.1.1.1 on 9"])
}

@Test func aReturnWaitsForFreshReportsAndTakesUpThoseMadeWhileStopped() {
    var r = routes(onWifi, [wifi])
    r.stop()
    #expect(r.followed.link == wifiLink, "the last path shows while stopped")
    r.start(at: 200)
    #expect(!r.reported)
    r.stop()
    let taken = r.report(onCell, at: 210)
    #expect(!taken)
    r.start(at: 220)
    #expect(r.followed.link == cellLink)
    #expect(sent(r, "icmp://1.1.1.1", at: 220.5).isEmpty)
    #expect(sent(r, "icmp://1.1.1.1", at: 221) == ["1.1.1.1 on 0"])
}

// MARK: - What an app can send

@Test func anAppSendsOnlyWhatTheEngineCanAndItsAdaptersAllow() {
    func ok(_ url: String) -> Bool { Probe(url)!.isSendable(on: [.wifi, .wired]) }
    #expect(ok("icmp://1.1.1.1"))
    #expect(ok("trace://1.1.1.1?via=Wi-Fi"))
    #expect(!ok("icmp://1.1.1.1?via=Cellular"))
    #expect(!ok("icmp://1.1.1.1?via=en0"))
    #expect(!ok("trace://1.1.1.1?proto=tcp:443"))
    #expect(!ok("cpu://"))
    #expect(ok("dns://1.1.1.1?type=AAAA"))
}
