import Foundation
import Testing
@testable import BlinkengraphsCore

private struct HostsOnly: Decodable {
    struct Diagnostics: Decodable { let reference_hosts: [ReferenceHost] }
    let diagnostics: Diagnostics
}
private struct Hosts: Decodable {
    struct Case: Decodable { let role: Role; let url: Probe; let chosen_target: [String]?; let expected: [String] }
    let cases: [Case]
}
private struct Judged: Decodable {
    struct Host: Decodable { let url: Probe; let stat: ProbeStats? }
    struct Case: Decodable { let hosts: [Host]; let expected: String? }
    let cases: [Case]
}

/// vectors/reference-hosts is the authority for who stands for an Internet member, and which one is read.
@Test func referenceHostVectors() throws {
    let root = try #require(Spec.root)
    func read<T: Decodable>(_ path: String, _: T.Type) throws -> T { try JSONDecoder().decode(T.self, from: Data(contentsOf: root.appendingPathComponent(path))) }
    let hosts = try read("defaults.json", HostsOnly.self).diagnostics.reference_hosts
    for c in try read("vectors/reference-hosts/hosts.json", Hosts.self).cases {
        #expect(ReferenceHost.standing(for: ProbeEntry(url: c.url), role: c.role, hosts: hosts, chosen: c.chosen_target ?? []).map(\.url.url) == c.expected)
    }
    for c in try read("vectors/reference-hosts/judged.json", Judged.self).cases {
        #expect(ReferenceHost.judged(c.hosts, loss: { $0.stat?.loss })?.url.url == c.expected)
    }
}

/// Without an app's own `references`, the defaults' hosts run beside each Internet member, and the
/// Path keeps the member's own.
@Test func theDefaultsReferenceHostsRun() throws {
    let config = try Defaults.decode(Spec.file("defaults.json")).probeConfig
    let probes = config.schedule(maxTimeoutMs: 2000).filter { $0.role == .icmpIP4 }
    #expect(probes.map(\.probe.host) == ["1.1.1.1", "8.8.8.8"])
    let saved = try JSONDecoder().decode(Diagnostics.self, from: JSONEncoder().encode(config.diagnostics))
    #expect(saved.referenceHosts.isEmpty && saved.normalized(defaults: config.diagnostics) == config.diagnostics)
}
