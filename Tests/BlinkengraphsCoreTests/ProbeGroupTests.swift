import Foundation
import Testing
import BlinkengraphsCore

private struct NormalizeFile: Decodable {
    struct Case: Decodable { var url: String; var expected: String?; var why: String }
    var cases: [Case]
}

/// spec rules/probe.md, "Normalizing".
@Test func probeURLVectors() throws {
    let d = try Defaults.decode(Spec.file("defaults.json"))
    let file = try JSONDecoder().decode(NormalizeFile.self, from: Spec.file("vectors/probe-url/normalize.json"))
    for c in file.cases {
        #expect(d.probe(c.url)?.url == c.expected, "\(c.url): \(c.why)")
    }
}

@Test func aNormalizedURLNormalizesToItself() throws {
    let file = try JSONDecoder().decode(NormalizeFile.self, from: Spec.file("vectors/probe-url/normalize.json"))
    for url in file.cases.compactMap(\.expected) {
        #expect(Probe(url, dnsQueryName: "cloudflare.com")?.url == url, "\(url)")
        #expect(try JSONDecoder().decode(Probe.self, from: JSONEncoder().encode(probe(url))) == probe(url))
    }
}

@Test func aProbeKnowsItsFamilyHostAndVia() {
    #expect(probe("icmp://1.1.1.1").family == .ip4)
    #expect(probe("https://[2606:4700:4700::1111]/").family == .ip6)
    #expect(probe("https://[2606:4700:4700::1111]/").host == "2606:4700:4700::1111")
    #expect(probe("icmp://example.com?family=ip6").family == .ip6)
    #expect(probe("icmp://example.com").family == .auto)
    #expect(probe("public://ip6").family == .ip6)
    #expect(probe("icmp://example.com").with(via: "en0").url == "icmp://example.com?via=en0")
    #expect(probe("icmp://example.com?via=en0").with(via: "auto").url == "icmp://example.com")
    #expect(probe("icmp://1.1.1.1").with(family: .ip6) == nil)
    #expect(probe("trace://1.1.1.1?proto=tcp:443").traceTCPPort == 443)
    #expect(probe("icmp://example.com").needsLookup && !probe("icmp://gateway").needsLookup && !probe("dns://system").needsLookup)
}

@Test func optionsDefaultByScheme() {
    #expect(ProbeEntry(url: probe("icmp://1.1.1.1")).graphed == ["latency", "loss"])
    #expect(ProbeEntry(url: probe("dns://1.1.1.1")).graphed.isEmpty)
    #expect(ProbeEntry(url: probe("public://ip4")).graphed.isEmpty)
    #expect(ProbeEntry(url: probe("cpu://")).metered == ["busy"])
    // spec 11 dropped `kernel` and `run_queue`; a config naming them still loads.
    #expect(ProbeEntry(url: probe("cpu://"), graph: ["busy", "kernel"]).graphed == ["busy"])
    #expect(ProbeEntry(url: probe("icmp://1.1.1.1")).metered.isEmpty)
    #expect(ProbeEntry(url: probe("icmp://1.1.1.1")).name == "1.1.1.1")
    #expect(ProbeEntry(url: probe("icmp://1.1.1.1"), label: "Cloudflare").name == "Cloudflare")
}

@Test func diagnosticsHasOneMemberPerRoleInRoleOrder() throws {
    let d = try Defaults.decode(Spec.file("defaults.json"))
    #expect(d.diagnostics.members.map(\.role) == Role.allCases)
    for m in d.diagnostics.members {
        #expect(m.role.accepting(m.entry.url) == m.entry.url, "\(m.role)")
    }
    let back = try JSONDecoder().decode(Diagnostics.self, from: JSONEncoder().encode(d.diagnostics))
    #expect(back.normalized(defaults: d.diagnostics) == d.diagnostics)
}

@Test func aRoleFixesItsFamilyNotItsHost() {
    #expect(Role.icmpIP4.accepting(probe("icmp://9.9.9.9"))?.url == "icmp://9.9.9.9")
    #expect(Role.icmpIP4.accepting(probe("icmp://example.com"))?.url == "icmp://example.com?family=ip4")
    #expect(Role.icmpIP6.accepting(probe("icmp://9.9.9.9")) == nil)
    #expect(Role.icmpIP4.accepting(probe("https://9.9.9.9/")) == nil)
    #expect(Role.directDNS.accepting(probe("dns://system")) == nil)
    #expect(Role.gateway.accepting(probe("icmp://192.168.1.1")) != nil)
}

@Test func aSavedDiagnosticsIsMadeWholeAgainstTheDefaults() throws {
    let d = try Defaults.decode(Spec.file("defaults.json"))
    var saved = d.diagnostics
    saved.members.removeAll { $0.role == .cpu }
    saved.members[1].entry.url = probe("icmp://9.9.9.9")
    saved.members[2].entry.url = probe("icmp://9.9.9.9") // IPv4 under icmp-ip6: refused
    saved.members.reverse()
    let whole = saved.normalized(defaults: d.diagnostics)
    #expect(whole.members.map(\.role) == Role.allCases)
    #expect(whole.member(.icmpIP4)?.entry.url.url == "icmp://9.9.9.9")
    #expect(whole.member(.icmpIP6)?.entry.url == d.diagnostics.member(.icmpIP6)?.entry.url)
}

@Test func aGroupListsAURLOnce() {
    let g = ProbeGroup(name: "Default", intervalMs: 1000, probes: [
        ProbeEntry(url: probe("icmp://9.9.9.9"), label: "first"), ProbeEntry(url: probe("tcp://9.9.9.9:443")),
        ProbeEntry(url: probe("ICMP://9.9.9.9/"), label: "again"),
    ])
    #expect(g.normalized.probes.map(\.name) == ["first", "9.9.9.9"])
    #expect(g.row(of: probe("tcp://9.9.9.9:443")) == 1)
}

/// The roles that run with the defaults: each Internet role twice, by its two Reference Hosts.
private let running = Role.allCases.flatMap { $0.isInternet ? [$0, $0] : [$0] }

@Test func theScheduleSharesProbesAndFollowsSwitches() throws {
    let d = try Defaults.decode(Spec.file("defaults.json"))
    var config = d.probeConfig
    let all = config.schedule(maxTimeoutMs: d.maxTimeoutMs)
    #expect(all.map(\.role) == running)
    #expect(all.first { $0.role == .captivePortal }?.intervalMs == 60_000)
    #expect(all.first { $0.role == .captivePortal }?.timeoutMs == 1000)
    #expect(all.first { $0.role == .publicIP4 }?.windowSeconds(recent: 30) == 900)
    #expect(all.first { $0.role == .icmpIP4 }?.label == "Cloudflare IPv4")
    #expect(all.first { $0.role == .icmpIP4 }?.meter == ["latency", "loss"])

    // One URL is one measurement: the shortest interval among the groups listing it runs.
    config.groups = [ProbeGroup(name: "Default", intervalMs: 5000, probes: [
        ProbeEntry(url: probe("icmp://1.1.1.1"), label: "mine"),
        ProbeEntry(url: probe("http://cp.cloudflare.com/generate_204"), intervalMs: 500),
        ProbeEntry(url: probe("tcp://example.com:443")), ProbeEntry(url: probe("icmp://8.8.8.8"), enabled: false),
    ])]
    let shared = config.schedule(maxTimeoutMs: d.maxTimeoutMs)
    #expect(shared.count == running.count + 1)
    #expect(shared.first { $0.role == .icmpIP4 }?.intervalMs == 1000)
    #expect(shared.first { $0.role == .captivePortal }?.intervalMs == 500)
    #expect(shared.first { $0.role == .captivePortal }?.timeoutMs == 500)
    #expect(shared.last?.probe.url == "tcp://example.com:443" && shared.last?.intervalMs == 5000 && shared.last?.role == nil)

    // Diagnostics' via rides on every network member, and net://auto follows it.
    config.diagnostics.via = "en0"
    let pinned = config.schedule(maxTimeoutMs: d.maxTimeoutMs)
    #expect(pinned.first { $0.role == .gateway }?.probe.url == "icmp://gateway?via=en0")
    #expect(pinned.first { $0.role == .net }?.probe.url == "net://en0")
    #expect(pinned.first { $0.role == .cpu }?.probe.url == "cpu://")

    // Off: no member runs, but a group's own listing of the same URL still does.
    config.diagnostics.enabled = false
    #expect(config.schedule(maxTimeoutMs: d.maxTimeoutMs).map(\.probe.url) == ["icmp://1.1.1.1", "http://cp.cloudflare.com/generate_204", "tcp://example.com:443"])
    #expect(config.schedule(maxTimeoutMs: d.maxTimeoutMs) { $0.scheme != .tcp }.count == 2)
}

@Test func theLayoutShowsCardsGraphsAndTraces() throws {
    let d = try Defaults.decode(Spec.file("defaults.json"))
    let layout = ProbeLayout(d.probeConfig.schedule(maxTimeoutMs: d.maxTimeoutMs))
    #expect(layout.cards.map(\.role) == [.gateway, .icmpIP4, .icmpIP4, .icmpIP6, .icmpIP6, .httpsIP4, .httpsIP4, .httpsIP6, .httpsIP6, .systemDNS, .directDNS, .captivePortal])
    #expect(layout.graphed.map(\.role) == [.gateway, .icmpIP4, .icmpIP6, .httpsIP4, .httpsIP6])
    #expect(layout.traced.map(\.role) == [.traceIP4, .traceIP6])
    #expect(layout.entry(probe("icmp://1.1.1.1"))?.family == .ipv4)
    #expect(layout.addresses == ["1.1.1.1", "2606:4700:4700::1111", "8.8.8.8", "2001:4860:4860::8888"])
    #expect(layout.entries.map(\.slot) == Array(0..<running.count))
}

@Test func signInOpensTheCaptivePortalMembersURL() throws {
    var diagnostics = try Defaults.decode(Spec.file("defaults.json")).diagnostics
    let url = try #require(diagnostics.member(.captivePortal)).entry.url.url
    #expect(diagnostics.signInURL?.absoluteString == url)
    diagnostics.members.removeAll { $0.role == .captivePortal }
    #expect(diagnostics.signInURL == nil)
}
