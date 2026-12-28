import BlinkengraphsCore
import Foundation
import Testing

/// Two hosts that stand for the internet, neither the member's own (ADR 0013).
private let first = probe("icmp://192.0.2.1"), second = probe("icmp://198.51.100.1")
private let gateway = probe("icmp://gateway")
private let wifi = Link(interface: "en0", gateway: "192.168.1.1")
private let t0 = 1_800_000_000.0

private func config(_ change: (inout ProbeConfig) -> Void = { _ in }) throws -> ProbeConfig {
    var c = try Defaults.decode(Spec.file("defaults.json")).probeConfig
    c.diagnostics.members.removeAll { $0.role != .gateway && $0.role != .icmpIP4 }
    c.references = [.icmpIP4: [ProbeEntry(url: first), ProbeEntry(url: second)]]
    change(&c)
    return c
}

/// The Verdict after ten seconds in which each Probe lost this share.
private func judged(_ lost: [Probe: Bool]) throws -> Measurements.Snapshot {
    var m = Measurements(defaults: try Defaults.decode(Spec.file("defaults.json")), settle: 0)
    m.setConfig(try config())
    m.setPath(link: wifi, up: true, viaVPN: false)
    m.resume(at: t0)
    for s in 1...10 {
        for (p, isLost) in lost {
            m.commit(.init(start: t0 + Double(s), end: t0 + Double(s) + 0.1, link: wifi, probe: p, outcome: isLost ? .failure : .success(ms: 12)))
        }
    }
    m.judgeSettled(now: t0 + 11)
    return m.snapshot(now: t0 + 11)
}

@Suite struct ReferencesTests {
    @Test func theyRunInPlaceOfTheMembersOwnURL() throws {
        let running = try config { $0.diagnostics.via = "Cellular" }.schedule(maxTimeoutMs: 1000)
        #expect(running.map(\.probe.url) == ["icmp://gateway?via=Cellular", "icmp://192.0.2.1?via=Cellular", "icmp://198.51.100.1?via=Cellular"])
        #expect(running.map(\.role) == [.gateway, .icmpIP4, .icmpIP4])
    }

    @Test func theyFollowTheMembersIntervalAndSwitch() throws {
        func change(_ edit: (inout ProbeEntry) -> Void) throws -> [ScheduledProbe] {
            try config { c in
                let i = c.diagnostics.members.firstIndex { $0.role == .icmpIP4 }!
                edit(&c.diagnostics.members[i].entry)
            }.schedule(maxTimeoutMs: 1000).filter { $0.role == .icmpIP4 }
        }
        #expect(try change { $0.intervalMs = 5000 }.map(\.intervalMs) == [5000, 5000])
        #expect(try change { $0.enabled = false }.isEmpty)
    }

    @Test func oneAnsweringIsEnough() throws {
        for (up, down) in [(first, second), (second, first)] {
            let s = try judged([gateway: false, up: false, down: true])
            #expect(s.findings == [.allClear])
            #expect(s.judged[.icmpIP4]?.loss == 0)
        }
    }

    @Test func allSilentIsTheProvider() throws {
        let s = try judged([gateway: false, first: true, second: true])
        #expect(s.findings.map(\.rule) == [.internetUnreachable])
        #expect(s.judged[.icmpIP4]?.loss == 1)
    }

    @Test func theyAreNotSaved() throws {
        let c = try config()
        let saved = try JSONEncoder().encode(c)
        let keys = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any]).keys
        #expect(Set(keys) == ["diagnostics", "groups"], "what earlier versions saved still loads")
        let back = try JSONDecoder().decode(ProbeConfig.self, from: saved)
        #expect(back.references.isEmpty)
        #expect(back.diagnostics.members == c.diagnostics.members && back.diagnostics.referenceHosts.isEmpty && back.groups == c.groups)
    }
}
