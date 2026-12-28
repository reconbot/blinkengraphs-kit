// spec rules/probe-group.md: Diagnostics, the user's Probe Groups, and which Probes run.
import Foundation

/// A Probe as a group lists it: its URL and the options that sit outside it, so changing one
/// keeps the Probe's History (spec rules/probe.md, "Options"). Nil takes the default.
public struct ProbeEntry: Codable, Equatable, Sendable {
    public var url: Probe
    public var label: String?
    public var graph: [String]?
    public var meter: [String]?
    public var intervalMs: Int?
    public var timeoutMs: Int?
    public var enabled: Bool?

    public init(url: Probe, label: String? = nil, graph: [String]? = nil, meter: [String]? = nil,
                intervalMs: Int? = nil, timeoutMs: Int? = nil, enabled: Bool? = nil) {
        self.url = url; self.label = label; self.graph = graph; self.meter = meter
        self.intervalMs = intervalMs; self.timeoutMs = timeoutMs; self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case url, label, graph, meter, intervalMs = "interval_ms", timeoutMs = "timeout_ms", enabled
    }

    public var isOn: Bool { enabled ?? true }
    /// The name the Panel shows: the label, else the URL's host.
    public var name: String { label ?? (url.host.isEmpty ? url.scheme.rawValue : url.host) }
    /// Local Probes draw every Metric; network Probes latency and loss, except `dns` and `public`.
    /// A series the Probe doesn't yield is dropped, so an old config naming one still loads.
    public var graphed: [String] {
        graph.map(yielded) ?? (url.scheme == .dns || url.scheme == .public ? [] : url.scheme.series)
    }
    /// Local Probes put every Metric on a Meter; network Probes none unless set.
    public var metered: [String] { meter.map(yielded) ?? (url.scheme.isLocal ? url.scheme.series : []) }

    private func yielded(_ names: [String]) -> [String] { names.filter { url.scheme.series.contains($0) } }
}

/// What the Verdict reads a Diagnostics member as (spec rules/probe-group.md, "Diagnostics").
/// Declared in the table's order, which Verdict ties follow.
public enum Role: String, Codable, CaseIterable, Sendable {
    case gateway
    case icmpIP4 = "icmp-ip4", icmpIP6 = "icmp-ip6", httpsIP4 = "https-ip4", httpsIP6 = "https-ip6"
    case traceIP4 = "trace-ip4", traceIP6 = "trace-ip6"
    case systemDNS = "system-dns", directDNS = "direct-dns", captivePortal = "captive-portal"
    case publicIP4 = "public-ip4", publicIP6 = "public-ip6"
    case cpu, memory, disk, net

    /// The IP version the role fixes; nil where the member's URL decides.
    public var family: Probe.Family? {
        switch self {
        case .icmpIP4, .httpsIP4, .traceIP4, .publicIP4: .ip4
        case .icmpIP6, .httpsIP6, .traceIP6, .publicIP6: .ip6
        default: nil
        }
    }

    /// The ICMP and HTTPS members the network rules judge (spec rules/verdict.md, "Roles").
    public var isInternet: Bool { [.icmpIP4, .icmpIP6, .httpsIP4, .httpsIP6].contains(self) }
    public var isICMP: Bool { self == .icmpIP4 || self == .icmpIP6 }
    public var isLocal: Bool { [.cpu, .memory, .disk, .net].contains(self) }

    var schemes: [Probe.Scheme] {
        switch self {
        case .gateway, .icmpIP4, .icmpIP6: [.icmp]
        case .httpsIP4, .httpsIP6: [.https]
        case .traceIP4, .traceIP6: [.trace]
        case .systemDNS, .directDNS: [.dns]
        case .captivePortal: [.http]
        case .publicIP4, .publicIP6: [.public]
        case .cpu: [.cpu]
        case .memory: [.memory]
        case .disk: [.disk]
        case .net: [.net]
        }
    }

    /// `probe` as this role's member runs it, or nil when the role can't take it. A member's
    /// host and parameters can change; its scheme and its family can't. A name under a
    /// fixed-family role carries that `family`; an IP literal must be of it.
    public func accepting(_ probe: Probe) -> Probe? {
        guard schemes.contains(probe.scheme), probe.via == nil else { return nil }
        switch self {
        case .systemDNS: return probe.isSystemDNS ? probe : nil
        case .directDNS: return probe.isSystemDNS ? nil : probe
        case .publicIP4, .publicIP6: return probe.family == family ? probe : nil
        default: return family.map { probe.with(family: $0) } ?? probe
        }
    }
}

/// The built-in Probe Group the Verdict reads: one member per role, all on one Link.
public struct Diagnostics: Codable, Equatable, Sendable {
    public struct Member: Codable, Equatable, Sendable, Identifiable {
        public var role: Role
        public var entry: ProbeEntry
        public var id: Role { role }

        public init(role: Role, entry: ProbeEntry) { self.role = role; self.entry = entry }

        enum CodingKeys: String, CodingKey { case role }

        // A member is its entry's keys plus `role`, in one object.
        public init(from decoder: Decoder) throws {
            role = try decoder.container(keyedBy: CodingKeys.self).decode(Role.self, forKey: .role)
            entry = try ProbeEntry(from: decoder)
        }

        public func encode(to encoder: Encoder) throws {
            try entry.encode(to: encoder)
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(role, forKey: .role)
        }
    }

    public var enabled: Bool
    public var intervalMs: Int
    /// The Followed Adapter: `auto` follows the default route, an adapter name pins it.
    public var via: String
    public var members: [Member]
    /// Who may stand beside an Internet member (ADR 0013). From the spec's defaults, so `encode`
    /// leaves it out and a saved Diagnostics takes the current ones in `normalized`.
    public var referenceHosts: [ReferenceHost]

    public init(enabled: Bool, intervalMs: Int, via: String, members: [Member], referenceHosts: [ReferenceHost] = []) {
        self.enabled = enabled; self.intervalMs = intervalMs; self.via = via; self.members = members
        self.referenceHosts = referenceHosts
    }

    enum CodingKeys: String, CodingKey { case enabled, intervalMs = "interval_ms", via, members, referenceHosts = "reference_hosts" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(enabled: try c.decode(Bool.self, forKey: .enabled), intervalMs: try c.decode(Int.self, forKey: .intervalMs),
                  via: try c.decode(String.self, forKey: .via), members: try c.decode([Member].self, forKey: .members),
                  referenceHosts: try c.decodeIfPresent([ReferenceHost].self, forKey: .referenceHosts) ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(intervalMs, forKey: .intervalMs)
        try c.encode(via, forKey: .via)
        try c.encode(members, forKey: .members)
    }

    public func member(_ role: Role) -> Member? { members.first { $0.role == role } }

    /// Where Sign in sends the browser: the Captive-portal member's URL, even with the member
    /// off, which a portal intercepts with its sign-in page (spec rules/verdict.md, Captive
    /// Portal). Nil unless it is plain web.
    public var signInURL: URL? {
        guard let probe = member(.captivePortal)?.entry.url, probe.scheme == .http || probe.scheme == .https else { return nil }
        return URL(string: probe.url)
    }

    /// A saved Diagnostics made whole against the defaults: one member per role in role order,
    /// the saved one where its role accepts its URL, else the default.
    public func normalized(defaults: Diagnostics) -> Diagnostics {
        var out = self
        out.referenceHosts = defaults.referenceHosts
        out.members = Role.allCases.compactMap { role in
            if var saved = member(role), let url = role.accepting(saved.entry.url) {
                saved.entry.url = url
                return saved
            }
            return defaults.member(role)
        }
        return out
    }
}

/// A named list of Probes the user switches on and off as one.
public struct ProbeGroup: Codable, Equatable, Sendable {
    public var name: String
    public var enabled: Bool
    public var intervalMs: Int
    public var probes: [ProbeEntry]

    public init(name: String, enabled: Bool = true, intervalMs: Int, probes: [ProbeEntry]) {
        self.name = name; self.enabled = enabled; self.intervalMs = intervalMs; self.probes = probes
    }

    enum CodingKeys: String, CodingKey { case name, enabled, intervalMs = "interval_ms", probes }

    /// A group lists a URL once: loading keeps the first of any repeats.
    public var normalized: ProbeGroup {
        var g = self, seen: Set<Probe> = []
        g.probes = probes.filter { seen.insert($0.url).inserted }
        return g
    }

    /// The row already listing `url`, which an editor names when it refuses a repeat.
    public func row(of url: Probe) -> Int? { probes.firstIndex { $0.url == url } }
}

/// One Probe as it runs: one URL with one `via` is one measurement and one History series,
/// whichever groups list it (spec rules/probe-group.md, "Shared Probes").
public struct ScheduledProbe: Equatable, Sendable, Identifiable {
    /// The URL with its `via`: Diagnostics' for a member.
    public var probe: Probe
    public var intervalMs: Int
    public var timeoutMs: Int
    /// Its Diagnostics role, when Diagnostics is on and lists it.
    public var role: Role?
    /// The options of the first group listing it, Diagnostics first.
    public var label: String
    public var graph: [String]
    public var meter: [String]
    public var id: Probe { probe }

    /// The stats window: `max(recent_window_s, 3 × interval)`, or the latency window from
    /// `latency_window_s` (spec rules/probe-stats.md).
    public func windowSeconds(recent: Double) -> Double { max(recent, 3 * Double(intervalMs) / 1000) }
    /// How long after its `at` a result can still arrive: `⌈timeout⌉ + 1` s (spec rules/history.md).
    public var graceSeconds: Int { (timeoutMs + 999) / 1000 + 1 }
}

/// Diagnostics and the user's groups: everything that decides which Probes run.
public struct ProbeConfig: Codable, Equatable, Sendable {
    public var diagnostics: Diagnostics
    public var groups: [ProbeGroup]
    /// Probes that take an Internet member's role in place of the spec's Reference Hosts, for an app
    /// whose target must not be one (ADR 0013). The app sets this each launch, so it is not saved.
    public var references: [Role: [ProbeEntry]] = [:]

    public init(diagnostics: Diagnostics, groups: [ProbeGroup], references: [Role: [ProbeEntry]] = [:]) {
        self.diagnostics = diagnostics; self.groups = groups; self.references = references
    }

    enum CodingKeys: String, CodingKey { case diagnostics, groups }

    /// The Probes to run, Diagnostics members first in role order, then the groups' in theirs.
    /// A shared Probe runs at the shortest interval among the groups that list it and are on,
    /// with that interval's timeout. `supports` drops Probes a platform can't run.
    public func schedule(maxTimeoutMs: Int, supports: (Probe) -> Bool = { _ in true }) -> [ScheduledProbe] {
        var out: [ScheduledProbe] = []
        func add(_ entry: ProbeEntry, probe: Probe, groupMs: Int, role: Role?) {
            guard entry.isOn, supports(probe) else { return }
            let interval = max(entry.intervalMs ?? groupMs, 1)
            let timeout = entry.timeoutMs ?? min(interval, maxTimeoutMs)
            if let i = out.firstIndex(where: { $0.probe == probe }) {
                if interval < out[i].intervalMs { out[i].intervalMs = interval; out[i].timeoutMs = timeout }
            } else {
                out.append(ScheduledProbe(probe: probe, intervalMs: interval, timeoutMs: timeout, role: role,
                                          label: entry.name, graph: entry.graphed, meter: entry.metered))
            }
        }
        if diagnostics.enabled {
            for m in diagnostics.members {
                if m.role.isInternet, m.entry.isOn {
                    let hosts = references[m.role] ?? ReferenceHost.standing(for: m.entry, role: m.role, hosts: diagnostics.referenceHosts)
                    for var host in hosts {
                        host.intervalMs = host.intervalMs ?? m.entry.intervalMs
                        host.timeoutMs = host.timeoutMs ?? m.entry.timeoutMs
                        add(host, probe: host.url.with(via: diagnostics.via), groupMs: diagnostics.intervalMs, role: m.role)
                    }
                    continue
                }
                // `net://auto` follows Diagnostics' `via` too.
                let probe = m.role == .net && m.entry.url.host == "auto" && diagnostics.via != "auto"
                    ? Probe("net://\(diagnostics.via)") ?? m.entry.url
                    : m.entry.url.with(via: diagnostics.via)
                add(m.entry, probe: probe, groupMs: diagnostics.intervalMs, role: m.role)
            }
        }
        for g in groups where g.enabled {
            for entry in g.normalized.probes { add(entry, probe: entry.url, groupMs: g.intervalMs, role: nil) }
        }
        return out
    }
}
