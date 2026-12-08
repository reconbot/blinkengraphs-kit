// How the running Probes appear: which get a card, which line a graph draws, and the colour
// each keeps. One place for the screen, the report and redaction to agree on.

public struct ProbeLayout: Equatable, Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public var probe: Probe
        public var label: String
        public var role: Role?
        /// Nil until a name resolves: `auto` takes the resolver's first address.
        public var family: IPFamily?
        /// Whether the Panel draws its latency.
        public var graphed: Bool
        /// Its place among the Probes, so its colour stays put when others change.
        public var slot: Int
        public var id: Probe { probe }
    }

    public var entries: [Entry]

    public init(_ schedule: [ScheduledProbe]) {
        entries = schedule.enumerated().map { slot, s in
            let family: IPFamily? = switch s.probe.family {
            case .ip4: .ipv4
            case .ip6: .ipv6
            case .auto: nil
            }
            return Entry(probe: s.probe, label: s.label, role: s.role, family: family,
                         graphed: s.graph.contains(Probe.latency), slot: slot)
        }
    }

    public func entry(_ probe: Probe) -> Entry? { entries.first { $0.probe == probe } }

    /// The Probes of the Latency Section that time a round trip, each with a card: ICMP, TCP,
    /// DNS, HTTP and HTTPS. A Hop Trace and a Public Address have their own.
    public var cards: [Entry] {
        entries.filter { [.icmp, .tcp, .dns, .http, .https].contains($0.probe.scheme) }
    }

    /// The cards whose latency the Panel graphs, in order.
    public var graphed: [Entry] { cards.filter(\.graphed) }

    /// Hop Traces: IPv4, then IPv6, then names.
    public var traced: [Entry] {
        let order = { (e: Entry) in e.family == .ipv4 ? 0 : e.family == .ipv6 ? 1 : 2 }
        return entries.filter { $0.probe.scheme == .trace }.enumerated()
            .sorted { (order($0.element), $0.offset) < (order($1.element), $1.offset) }.map(\.element)
    }

    /// The Probes' address-literal hosts, which identify nobody: a redacted report keeps them.
    public var addresses: Set<String> {
        Set(entries.filter { $0.probe.literalFamily != nil }.map(\.probe.host))
    }
}
