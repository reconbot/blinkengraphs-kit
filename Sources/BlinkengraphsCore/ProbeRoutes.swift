import Foundation

/// The kind of interface a Link is. Its raw value is the adapter name a Probe's `via` takes on
/// every Apple platform (ADR 0010).
public enum LinkKind: String, CaseIterable, Sendable { case wifi = "Wi-Fi", cellular = "Cellular", wired = "Ethernet" }

/// The default route as the app's path watcher sees it, reduced to what Probes need.
public struct RoutePath: Equatable, Sendable {
    /// Up until the watcher says otherwise, so launch doesn't flash Offline.
    public var satisfied: Bool
    public var link: Link
    /// BSD name of the preferred interface (en0, pdp_ip0, utun3).
    public var interfaceName: String?
    /// The Gateway's IPv4 address, when the path has one.
    public var gateway: String?
    public var ipv4: Bool
    public var ipv6: Bool
    /// The preferred interface is a tunnel: a VPN, iCloud Private Relay or a Tailscale exit node.
    public var vpn: Bool

    public init(satisfied: Bool = true, link: Link = Link(interface: "none", gateway: nil), interfaceName: String? = nil,
                gateway: String? = nil, ipv4: Bool = false, ipv6: Bool = false, vpn: Bool = false) {
        self.satisfied = satisfied; self.link = link; self.interfaceName = interfaceName; self.gateway = gateway
        self.ipv4 = ipv4; self.ipv6 = ipv6; self.vpn = vpn
    }
}

/// One active Link besides the default route, as its own typed path monitor sees it.
public struct LinkPath: Equatable, Sendable {
    public typealias Kind = LinkKind
    public var kind: Kind
    public var link: Link
    /// For IP_BOUND_IF: Probes on this Link leave through this interface.
    public var index: UInt32
    public var gateway: String?
    public var ipv4: Bool
    public var ipv6: Bool

    public init(kind: Kind, link: Link, index: UInt32, gateway: String?, ipv4: Bool, ipv6: Bool) {
        self.kind = kind; self.link = link; self.index = index; self.gateway = gateway; self.ipv4 = ipv4; self.ipv6 = ipv6
    }
}

extension Probe {
    /// Whether the kit's `ProbeEngine` can send it from an app that offers `adapters`: a network
    /// Probe whose `via` is one of them, a Hop Trace by ICMP only, and a DNS record type it can encode.
    public func isSendable(on adapters: [LinkKind]) -> Bool {
        !scheme.isLocal && (via.map { name in adapters.contains { $0.rawValue == name } } ?? true) && traceTCPPort == nil
            && (scheme != .dns || DNSRecord.code(recordType) != nil)
    }
}

/// Which Link each Probe goes out on, and when that Link may be measured (ADR 0011). The app's
/// path watchers report to it; `round` answers with what to send.
///
/// Times are Unix seconds. A report made while stopped is kept and taken up by `start`.
public struct ProbeRoutes: Sendable {
    /// One Link a Probe goes out on.
    public struct Leg: Equatable, Sendable {
        public var link: Link
        /// Non-zero pins the Probe to that interface; zero goes wherever the OS sends traffic.
        public var interface: UInt32 = 0
        /// The same pin by type; nil on the default route.
        public var kind: LinkKind?
        public var gateway: String?
        public var ipv4: Bool
        public var ipv6: Bool
        /// When the Link last changed, which tells it from the same Link after a change.
        fileprivate var since: Double
    }

    /// One Round's work.
    public struct Round: Sendable {
        public struct Send: Sendable {
            public var scheduled: ScheduledProbe
            public var leg: Leg
            public var address: String
        }
        /// A Probe that sends nothing and says why (spec rules/probe.md, "Results").
        public struct Silent: Sendable {
            public var probe: Probe
            public var link: Link
            public var why: Measurements.NotSent
        }
        public var sends: [Send] = []
        public var silent: [Silent] = []
    }

    /// What the OS resolver last said of a Probe's name.
    public enum Name: Sendable {
        case found(String)
        /// It doesn't resolve.
        case unresolved
        /// Not looked up yet.
        case unknown
    }

    /// Seconds a Link must hold before it is measured (spec rules/history.md, "Link settle").
    public static let quiet = 1.0

    /// The adapter Diagnostics' `via` pins, or `auto`.
    public var via: String
    /// Every working Link by kind, the default-route one included.
    public private(set) var linkPaths: [LinkKind: LinkPath] = [:]
    private var defaultPath = RoutePath()
    private var defaultSettle = PathSettle(quiet: quiet)
    private var linkSettles: [LinkKind: PathSettle] = [:]
    /// The default route's first report since `start`; nil until then.
    private var reportedAt: Double?
    /// Between `start` and `stop`.
    public private(set) var measuring = false
    /// Reports made while stopped.
    private var pending: (route: RoutePath?, links: [LinkKind: LinkPath?]) = (nil, [:])

    public init(via: String = "auto") { self.via = via }

    // MARK: - Reports

    /// Measuring begins: every Link settles anew, since it may have changed unseen.
    public mutating func start(at now: Double) {
        defaultSettle.reset()
        linkSettles = [:]
        linkPaths = [:]
        reportedAt = nil
        measuring = true
        let waiting = pending
        pending = (nil, [:])
        for (kind, l) in waiting.links { report(kind, l, at: now) }
        if let route = waiting.route { report(route, at: now) }
    }

    /// Measuring ends. `keepingPaths` when it starts again at once with the same watchers, which
    /// report only changes, so what they last said still holds.
    public mutating func stop(keepingPaths: Bool = false) {
        if measuring, keepingPaths {
            pending = (reported ? defaultPath : nil, linkPaths.mapValues { Optional($0) })
        }
        measuring = false
    }

    /// The default route changed, or the watcher's first report. Returns whether `followed` may
    /// have changed.
    @discardableResult
    public mutating func report(_ route: RoutePath, at now: Double) -> Bool {
        guard measuring else { pending.route = route; return false }
        defaultPath = route
        if reportedAt == nil { reportedAt = now }
        defaultSettle.report(.init(link: route.link, up: route.satisfied, ipv4: route.ipv4, ipv6: route.ipv6), at: now)
        return true
    }

    /// One kind's working Link, or nil when that kind has none. Returns whether `followed` may
    /// have changed.
    @discardableResult
    public mutating func report(_ kind: LinkKind, _ l: LinkPath?, at now: Double) -> Bool {
        guard measuring else { pending.links[kind] = .some(l); return false }
        linkPaths[kind] = l
        var settle = linkSettles[kind] ?? PathSettle(quiet: Self.quiet)
        if let l {
            settle.report(.init(link: l.link, up: true, ipv4: l.ipv4, ipv6: l.ipv6), at: now)
        } else {
            settle.reset()
        }
        linkSettles[kind] = settle
        return pinned == kind.rawValue && reported
    }

    // MARK: - What is up

    /// The default route has been reported since `start`.
    public var reported: Bool { reportedAt != nil }

    /// The Links that are up, by the adapter name a `via` takes.
    public var adapters: [String: Link] {
        Dictionary(uniqueKeysWithValues: linkPaths.map { ($0.key.rawValue, $0.value.link) })
    }

    /// The Followed Adapter's path: the default route, or the adapter `via` pins.
    public var followed: RoutePath {
        guard let pinned else { return defaultPath }
        guard let l = adapter(pinned) else { return RoutePath(satisfied: false) }
        return RoutePath(satisfied: true, link: l.link, interfaceName: l.link.interface, gateway: l.gateway,
                         ipv4: l.ipv4, ipv6: l.ipv6)
    }

    /// The adapter `via` pins, when it isn't up. With no path at all it is nil: the Verdict says
    /// that, rather than blame the adapter.
    public var missing: String? {
        guard let pinned, adapter(pinned) == nil, defaultPath.satisfied else { return nil }
        return pinned
    }

    /// The default route's interface when it is a tunnel, which may not carry every address.
    public var tunnel: String? { defaultPath.vpn ? defaultPath.interfaceName : nil }

    /// The Links being measured, the followed one first; `measures` is asked of each one besides
    /// the default route.
    public func links(at now: Double, measures: (LinkKind) -> Bool) -> [Link] {
        // A pinned adapter is the one Link measured; the default route isn't another to compare.
        [followed.link] + (pinned == nil ? others(at: now, measures: measures).map(\.link) : [])
    }

    // MARK: - Rounds

    /// Whether waiting could let one of `probes` run: its Link is up and settling, or not
    /// reported yet.
    public func settling(_ probes: [ScheduledProbe], at now: Double) -> Bool {
        probes.contains { s in
            switch route(of: s.probe, at: now) {
            case .settling: true
            case .leg, .missing, .down: false
            }
        }
    }

    /// Where `probe` goes out in a Round begun at `start`: its `via` adapter alone; without one,
    /// the default route and, but for a Hop Trace or a Public Address, each other Link measured.
    public func legs(of probe: Probe, at start: Double, measures: (LinkKind) -> Bool) -> [Leg] {
        var out: [Leg] = []
        if case .leg(let leg) = route(of: probe, at: start) { out.append(leg) }
        if probe.via == nil, probe.scheme != .trace, probe.scheme != .public {
            out += others(at: start, measures: measures)
        }
        return out
    }

    /// What a Round of `probes` begun at `start` sends. `name` is asked only of a Probe whose host
    /// is a name; `tunnelCarries`, only on a tunnel, says whether it routes an address.
    public func round(_ probes: [ScheduledProbe], at start: Double, measures: (LinkKind) -> Bool,
                      name: (Probe) -> Name, tunnelCarries: (String) -> Bool = { _ in true }) -> Round {
        var round = Round()
        for s in probes {
            if case .missing = route(of: s.probe, at: start) {
                round.silent.append(.init(probe: s.probe, link: followed.link, why: .unreachable))
            }
            for leg in legs(of: s.probe, at: start, measures: measures) {
                switch destination(of: s.probe, on: leg, name: name, tunnelCarries: tunnelCarries) {
                case .address(let a): round.sends.append(.init(scheduled: s, leg: leg, address: a))
                case .notSent(let why): round.silent.append(.init(probe: s.probe, link: leg.link, why: why))
                case .skip: break
                }
            }
        }
        return round
    }

    /// Whether a Round sent on `leg` still measured that Link: one the path changed under
    /// measured the switch, not the network.
    public func stands(_ leg: Leg, at now: Double) -> Bool {
        let settle = leg.kind.map { linkSettles[$0] } ?? defaultSettle
        guard let settle else { return false }
        return settle.since == leg.since && settle.ready(at: now)
    }

    // MARK: - Private

    private var pinned: String? { via == "auto" ? nil : via }

    private func adapter(_ name: String) -> LinkPath? { LinkKind(rawValue: name).flatMap { linkPaths[$0] } }

    private enum Route {
        case leg(Leg)
        case settling
        /// Its `via` adapter isn't up.
        case missing
        /// There is no default route.
        case down
    }

    /// The one Link `probe` is set to: its `via` adapter's, else the default route's. `measures`
    /// isn't asked: naming the adapter is the user's yes, even to cellular.
    private func route(of probe: Probe, at now: Double) -> Route {
        guard let reportedAt else { return .settling }
        guard let name = probe.via else {
            guard defaultPath.satisfied else { return .down }
            let d = defaultPath
            return defaultSettle.ready(at: now)
                ? .leg(Leg(link: d.link, gateway: d.gateway, ipv4: d.ipv4, ipv6: d.ipv6, since: defaultSettle.since))
                : .settling
        }
        guard let l = adapter(name) else {
            // Each kind has its own watcher, which may report a moment after the default route's.
            return now - reportedAt < Self.quiet ? .settling : .missing
        }
        return leg(l, at: now).map(Route.leg) ?? .settling
    }

    private func leg(_ l: LinkPath, at now: Double) -> Leg? {
        guard let settle = linkSettles[l.kind], settle.ready(at: now) else { return nil }
        return Leg(link: l.link, interface: l.index, kind: l.kind, gateway: l.gateway, ipv4: l.ipv4, ipv6: l.ipv6,
                   since: settle.since)
    }

    /// Each settled Link besides the default route that the app measures. None with no default
    /// route (spec rules/probe-stats.md), or while Diagnostics pins an adapter.
    private func others(at now: Double, measures: (LinkKind) -> Bool) -> [Leg] {
        guard pinned == nil, reported, defaultPath.satisfied else { return [] }
        return [LinkKind.wifi, .wired, .cellular].compactMap { kind in
            guard let l = linkPaths[kind], l.link.interface != defaultPath.link.interface, measures(kind) else { return nil }
            return leg(l, at: now)
        }
    }

    private enum Destination {
        case address(String)
        case notSent(Measurements.NotSent)
        /// Nothing to say yet, or not this Link's to measure.
        case skip
    }

    /// IPv6 needs IPv6 on the Link. IPv4 needs IPv4, or IPv6 that the OS may translate (464XLAT);
    /// a send that then finds no route reports `unreachable`. Through a VPN, a host the tunnel
    /// doesn't route is skipped (spec rules/probe-stats.md).
    private func destination(of probe: Probe, on leg: Leg, name: (Probe) -> Name, tunnelCarries: (String) -> Bool) -> Destination {
        // The OS resolver needs no address.
        if probe.isSystemDNS { return .address(Probe.system) }
        let address: String
        if probe.isGateway {
            guard let gateway = leg.gateway else { return .skip }
            address = gateway
        } else if probe.literalFamily != nil {
            address = probe.host
        } else {
            switch name(probe) {
            case .found(let a): address = a
            case .unresolved: return .notSent(.unresolved)
            case .unknown: return .skip
            }
        }
        guard address.contains(":") ? leg.ipv6 : leg.ipv4 || leg.ipv6 else { return .notSent(.unreachable) }
        if leg.kind == nil, tunnel != nil, !tunnelCarries(address) { return .skip }
        return .address(address)
    }
}
