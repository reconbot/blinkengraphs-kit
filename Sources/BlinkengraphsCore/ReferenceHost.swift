/// A host known to answer, which shows whether the internet works (spec rules/probe-group.md, "Reference Hosts").
public struct ReferenceHost: Codable, Equatable, Sendable {
    public var name: String
    public var ip4: String
    public var ip6: String
    public init(name: String, ip4: String, ip6: String) { self.name = name; self.ip4 = ip4; self.ip6 = ip6 }

    /// Two, so one host's outage is not the internet's.
    private static let count = 2

    /// Who stands for an Internet member, in order: its own URL, then `hosts`. `chosen` are the
    /// addresses and names of the one target an app measures, whose own silence can't say whose fault it is.
    public static func standing(for member: ProbeEntry, role: Role, hosts: [ReferenceHost], chosen: [String] = []) -> [ProbeEntry] {
        guard role.isInternet, let family = role.family else { return [member] }
        // A target is out at any of its addresses.
        let out = Set(chosen + hosts.filter { chosen.contains($0.ip4) || chosen.contains($0.ip6) }.flatMap { [$0.ip4, $0.ip6] })
        let own = out.contains(member.url.host) ? [] : [member]
        let others = hosts.compactMap { host -> ProbeEntry? in
            let address = family == .ip4 ? host.ip4 : host.ip6
            guard !out.contains(address), own.isEmpty || address != member.url.host,
                  let probe = Probe("\(member.url.scheme.rawValue)://\(address.contains(":") ? "[\(address)]" : address)") else { return nil }
            return ProbeEntry(url: probe, label: "\(host.name) \(family == .ip4 ? "IPv4" : "IPv6")", graph: [])
        }
        return Array((own + others).prefix(count))
    }

    /// The one the Verdict reads: it loses least, the first of equals. Nil where none has stats.
    static func judged<T>(_ standing: [T], loss: (T) -> Double?) -> T? {
        standing.reduce(nil) { best, next in
            guard let l = loss(next) else { return best }
            return best.flatMap(loss).map { l < $0 } ?? true ? next : best
        }
    }
}
