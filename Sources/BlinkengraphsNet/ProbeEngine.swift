// Darwin only: Network.framework, BSD sockets and dnssd. On Linux this file builds empty, so
// BlinkengraphsCore's tests still run there.
#if canImport(Network)
import BlinkengraphsCore
import Foundation
import Observation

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

/// Runs the scheduled network Probes, feeds their results to `Measurements`, keeps History on
/// disk and publishes one snapshot per refresh. The app owns the path watchers and reports to
/// `apply`; local schemes (`cpu://` and the rest) are the app's to sample, through `recordLocal`.
/// Moved from the iOS Monitor so both Apple apps measure the same way (ADR 0007).
@MainActor @Observable
public final class ProbeEngine {
    /// Observed: each write re-renders, so it changes once per refresh.
    public private(set) var snapshot: Measurements.Snapshot
    /// The Followed Adapter's: the default route, or the adapter Diagnostics' `via` pins.
    public private(set) var route = RoutePath()
    /// Hop names by address, from reverse DNS (spec rules/hop-trace.md, "Names").
    public private(set) var hopNames: [String: String] = [:]
    public private(set) var now = Date().timeIntervalSince1970
    public private(set) var schedule: [ScheduledProbe]
    /// The default route as the watcher reported it; `route` is the Link Diagnostics follows, which
    /// its `via` may pin elsewhere.
    @ObservationIgnored private var defaultPath = RoutePath()
    /// Every working Link by kind, the default-route one included. Its kind's name is what a
    /// Probe's `via` takes (spec rules/probe.md, "Parameters").
    public private(set) var linkPaths: [LinkKind: LinkPath] = [:]

    /// Whether to measure a working Link besides the default route; iOS asks before cellular.
    @ObservationIgnored public var measuresLink: @MainActor (LinkKind) -> Bool = { _ in true }

    public var history: History { measurements.history }
    /// Each rule's stretch in the settled Verdict, for Recent events (spec rules/episodes.md).
    public var episodes: Episodes { measurements.episodes }

    @ObservationIgnored private var measurements: Measurements
    @ObservationIgnored private let store: HistoryStore
    @ObservationIgnored private var loaded = false
    /// Started and loaded: path reports apply now. Before that they wait in `pending`, since the
    /// app may start its watchers while History is still loading.
    @ObservationIgnored private var measuring = false
    @ObservationIgnored private var pending: (route: RoutePath?, links: [LinkKind: LinkPath?]) = (nil, [:])
    /// How often History reaches disk while measuring; the spec allows at most 10 s.
    public static let saveEvery: Duration = .seconds(5)
    @ObservationIgnored private var namesRequested: Set<String> = []
    @ObservationIgnored private let defaults: Defaults
    @ObservationIgnored private var config: ProbeConfig
    @ObservationIgnored private let supports: (Probe) -> Bool
    /// A name and the IP version asked of it: `auto` takes the resolver's first address.
    private struct Lookup: Hashable, Sendable {
        var host: String
        var family: Probe.Family
    }
    /// Names resolved, and when; looked up again after 60 s and when the Link changes
    /// (spec rules/probe.md, "Names").
    @ObservationIgnored private var resolved: [Lookup: (address: String?, at: Double)] = [:]
    public static let lookupEvery = 60.0
    @ObservationIgnored private let runners: ProbeRunners
    /// The watcher has reported since measuring began; its next change of Link is a real one.
    @ObservationIgnored private var pathSeen = false
    /// The default route was reported since measuring began.
    @ObservationIgnored private var reported = false
    /// Each Link besides the default route waits out its own settle after it appears or changes.
    @ObservationIgnored private var linkSettles: [LinkKind: PathSettle] = [:]
    /// Which interface the OS routes each address through, for a VPN's split tunnel.
    @ObservationIgnored private var routes: [String: (interface: String?, at: Double)] = [:]
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// Probes wait for the path to settle after a network change (iOS ADR 0013).
    @ObservationIgnored private var settle = PathSettle(quiet: 1)
    /// A Probe this slow doesn't wait for its next Round after a network change: the
    /// Captive-portal and Public Address members run again at once.
    public static let slowMs = 10_000

    /// `supports` drops the Probes this app can't send; `resumeSettle` is how much longer the
    /// Pause lasts after a resume (spec rules/history.md, "Pauses").
    public init(defaults: Defaults, config: ProbeConfig, store: HistoryStore, resumeSettle: Double,
                supports: @escaping (Probe) -> Bool = { _ in true }) {
        self.defaults = defaults
        self.config = config
        self.store = store
        self.supports = supports
        var measurements = Measurements(defaults: defaults, settle: resumeSettle)
        measurements.setConfig(config, supports: supports)
        self.measurements = measurements
        schedule = measurements.schedule
        snapshot = measurements.snapshot(now: Date().timeIntervalSince1970)
        runners = ProbeRunners(dnsQueryName: defaults.dnsQueryName, systemDNSDomain: defaults.systemDNSDomain)
    }

    public var running: Bool { !tasks.isEmpty }

    /// Launch, or a return from the background. The first call loads History from disk first.
    /// Start the path watchers after this: a report from before it is applied once loading ends,
    /// as is any report that arrives while the engine is stopped. `after` is `.wake` when a desktop
    /// woke from sleep or launched at sign-in (spec rules/history.md, "Pauses").
    public func start(after resume: Pause.Resume = .other) {
        guard tasks.isEmpty else { return }
        guard loaded else {
            tasks.append(Task { [weak self] in
                await self?.load()
                guard let self, !Task.isCancelled else { return }
                self.tasks = []
                self.start(after: resume)
            })
            return
        }
        // The Pause ends a settle time from now.
        measurements.resume(at: Date().timeIntervalSince1970, after: resume)
        // The path may have changed while we were away; wait for the watcher's first report.
        settle.reset()
        pathSeen = false
        reported = false
        resolved = [:]
        linkPaths = [:]
        measurements.setAdapters([:])
        linkSettles = [:]
        measuring = true
        let waiting = pending
        pending = (nil, [:])
        // Links first, so a pinned adapter is known when the route is applied.
        for (kind, l) in waiting.links { apply(kind, l) }
        if let r = waiting.route { apply(r) }

        // Probes sharing an interval share a Round; a Hop Trace and a Public Address run their own.
        let network = schedule.filter { !$0.probe.scheme.isLocal }
        let timed = network.filter { $0.probe.scheme != .trace && $0.probe.scheme != .public }
        for interval in Set(timed.map(\.intervalMs)).sorted() {
            let probes = timed.filter { $0.intervalMs == interval }
            rounds(everyMs: interval) { await $0.probeOnce(start: $1, probes: probes) }
        }
        for s in network where s.probe.scheme == .trace {
            rounds(everyMs: s.intervalMs) { await $0.sweepOnce(s, start: $1) }
        }
        for s in network where s.probe.scheme == .public {
            rounds(everyMs: s.intervalMs) { engine, _ in await engine.lookUpPublicAddress(s) }
        }
        // The rules run and settle once per Diagnostics interval (spec rules/verdict.md,
        // "Settling"); the screen follows them, so it also follows the clock.
        repeating(every: .milliseconds(config.diagnostics.intervalMs)) { $0.judge() }
        repeating(every: Self.saveEvery) { await $0.save() }
    }

    /// After the user edits Diagnostics or a group: measure the new schedule from the next Round.
    public func setConfig(_ config: ProbeConfig) {
        guard config != self.config else { return }
        self.config = config
        measurements.setConfig(config, supports: supports)
        schedule = measurements.schedule
        if !tasks.isEmpty {
            // The watchers report only changes, so what they last said still holds.
            let known = (route: reported ? defaultPath : nil, links: linkPaths.mapValues { Optional($0) })
            let wasMeasuring = measuring
            stop()
            // Still loading, the reports are already waiting in `pending`.
            if wasMeasuring { pending = known }
            start()
        }
        publish()
    }

    /// Stops measuring. A Round still in flight is cut by this Pause and records nothing. The
    /// returned save writes the Pause to disk; iOS keeps itself alive until it ends, since it may
    /// end a suspended app without running any more of its code.
    @discardableResult
    public func stop() -> Task<Void, Never> {
        tasks.forEach { $0.cancel() }
        tasks = []
        measuring = false
        let now = Date().timeIntervalSince1970
        measurements.pause(at: now)
        measurements.mark(at: now)
        let records = measurements.takeUnsaved()
        let episodes = measurements.episodes.list
        let store = store
        publish()
        return Task {
            await store.append(records, now: Int(now))
            await store.saveEpisodes(episodes)
        }
    }

    /// One value of a local series (`cpu://` and the rest), sampled by the app.
    @discardableResult
    public func recordLocal(_ probe: Probe, series: String, value: Double, at: Double) -> Bool {
        measurements.recordLocal(probe, series: series, value: value, at: at)
    }

    /// A local Probe's latest reading, for the Verdict's evidence (the busiest process, the disk).
    public func setLast(_ details: ProbeDetails, of probe: Probe) {
        measurements.setLast(details, of: probe)
    }

    /// The fastest upload the app has seen, for the upload-saturation rule.
    public func setUploadPeak(_ bps: Double) {
        measurements.setUploadPeak(bps)
    }

    /// The default route changed, or the watcher's first report.
    public func apply(_ state: RoutePath) {
        guard measuring else { return pending.route = state }
        defaultPath = state
        reported = true
        follow()
    }

    /// The adapter Diagnostics' `via` pins; nil follows the default route.
    private var pinned: String? { config.diagnostics.via == "auto" ? nil : config.diagnostics.via }

    /// Takes up the Link Diagnostics follows now.
    private func follow() {
        var state = defaultPath
        var missing: String?
        if let pinned {
            if let l = adapter(pinned) {
                state = RoutePath(satisfied: true, link: l.link, interfaceName: l.link.interface, gateway: l.gateway,
                                  ipv4: l.ipv4, ipv6: l.ipv6, vpn: false)
            } else {
                state = RoutePath(satisfied: false, link: Link(interface: "none", gateway: nil))
                // With no path at all the Verdict says so, rather than blame the adapter.
                if defaultPath.satisfied { missing = pinned }
            }
        }
        route = state
        let at = Date().timeIntervalSince1970
        settle.report(.init(link: state.link, up: state.satisfied, ipv4: state.ipv4, ipv6: state.ipv6), at: at)
        let changed = measurements.setPath(link: state.link, up: state.satisfied || missing != nil, viaVPN: state.vpn,
                                           viaMissing: missing, at: at)
        // The first report after measuring began is covered by every Probe's first Round.
        if changed, pathSeen {
            // Names are looked up again whenever the Link changes (spec rules/probe.md, "Names").
            resolved = [:]
            Task { [weak self] in await self?.afterLinkChange() }
        }
        pathSeen = true
        publish()
    }

    /// One kind's working Link, or nil when that kind has none.
    public func apply(_ kind: LinkKind, _ l: LinkPath?) {
        guard measuring else { return pending.links[kind] = .some(l) }
        linkPaths[kind] = l
        var settle = linkSettles[kind] ?? PathSettle(quiet: 1)
        if let l {
            settle.report(.init(link: l.link, up: true, ipv4: l.ipv4, ipv6: l.ipv6), at: Date().timeIntervalSince1970)
        } else {
            settle.reset()
        }
        linkSettles[kind] = settle
        measurements.setAdapters(Dictionary(uniqueKeysWithValues: linkPaths.map { ($0.key.rawValue, $0.value.link) }))
        if pinned == kind.rawValue, reported { follow() }
    }

    /// The working Link of the adapter a `via` names.
    private func adapter(_ name: String) -> LinkPath? { LinkKind(rawValue: name).flatMap { linkPaths[$0] } }

    /// Restores History and Episodes from disk once, at launch: a kill leaves a Pause from the
    /// newest record to now. Steps that ended while the app was away are written, then the Archive
    /// file is rewritten to what retention keeps. History that crashes this twice in a row is deleted.
    private func load() async {
        guard !loaded else { return }
        let records = await store.load()
        let episodes = await store.loadEpisodes()
        var history = History(defaults: defaults)
        history.replay(records)
        let now = Date().timeIntervalSince1970
        measurements.restore(history, launch: now)
        measurements.restoreEpisodes(episodes)
        measurements.advance(now: now)
        _ = measurements.takeUnsaved()
        await store.compact(measurements.history.archiveRecords)
        await store.prune(rawCutoff: measurements.history.rawCutoff(now: Int(now)))
        await store.finishLoad()
        loaded = true
    }

    /// What changed since the last save reaches disk. While nothing else happens, as when Offline,
    /// a mark records that measuring went on.
    private func save() async {
        let now = Date().timeIntervalSince1970
        var records = measurements.takeUnsaved()
        if !records.contains(where: { if case .result = $0 { true } else { false } }) {
            measurements.mark(at: now)
            records += measurements.takeUnsaved()
        }
        await store.append(records, now: Int(now))
        await store.saveEpisodes(measurements.episodes.list)
        await store.prune(rawCutoff: measurements.history.rawCutoff(now: Int(now)))
    }

    /// Rounds on the spec's fixed grid (RoundClock); `work` gets each Round's start.
    private func rounds(everyMs interval: Int, _ work: @escaping @MainActor @Sendable (ProbeEngine, Double) async -> Void) {
        tasks.append(Task { [weak self] in
            var clock = RoundClock(start: Date().timeIntervalSince1970, interval: Double(interval) / 1000)
            while !Task.isCancelled {
                guard let self else { return }
                await work(self, clock.start)
                clock.finished(at: Date().timeIntervalSince1970)
                let wait = clock.start - Date().timeIntervalSince1970
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            }
        })
    }

    /// On a fixed beat: each round starts `interval` after the last one started, not after it
    /// ended. A round that overruns starts the next one at once.
    private func repeating(every interval: Duration, _ work: @escaping @MainActor @Sendable (ProbeEngine) async -> Void) {
        tasks.append(Task { [weak self] in
            let clock = ContinuousClock()
            var next = clock.now
            while !Task.isCancelled {
                guard let self else { return }
                await work(self)
                next = max(next + interval, clock.now)
                try? await Task.sleep(until: next, clock: clock)
            }
        })
    }

    /// Settling's clock: seconds that only move forward, so a wall-clock change can't stretch
    /// or cut a hold.
    @ObservationIgnored private let launched = ContinuousClock.now

    private func judge() {
        let elapsed = ContinuousClock.now - launched
        let clock = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        measurements.judge(now: Date().timeIntervalSince1970, clock: clock)
        publish()
    }

    private func publish() {
        now = Date().timeIntervalSince1970
        measurements.advance(now: now)
        snapshot = measurements.snapshot(now: now)
    }

    /// A Link Probes run on: the default route, unbound so it goes wherever the OS sends
    /// traffic, or another active Link, pinned to its interface.
    private struct Measured {
        var link: Link
        var interface: UInt32
        var kind: LinkKind?
        var gateway: String?
        var ipv4: Bool
        var ipv6: Bool
        var isDefault: Bool
    }

    private var defaultRoute: Measured {
        Measured(link: route.link, interface: 0, kind: nil, gateway: route.gateway, ipv4: route.ipv4, ipv6: route.ipv6,
                 isDefault: true)
    }

    private func oneLink(_ l: LinkPath) -> Measured {
        Measured(link: l.link, interface: l.index, kind: l.kind, gateway: l.gateway, ipv4: l.ipv4, ipv6: l.ipv6,
                 isDefault: false)
    }

    /// The one Link a Probe set to an adapter runs on, once it has settled. It takes no
    /// `measuresLink`: naming the adapter is the user's yes, even to cellular.
    private enum Via {
        case link(Measured)
        case settling
        case missing
    }

    private func via(_ name: String) -> Via {
        guard let l = adapter(name) else { return .missing }
        return linkSettles[l.kind]?.ready(at: Date().timeIntervalSince1970) == true ? .link(oneLink(l)) : .settling
    }

    /// The default-route Link, then each other working Link the app measures: where a Probe
    /// without `via` runs. While Diagnostics pins an adapter there is only the default route.
    private var measured: [Measured] {
        guard defaultPath.satisfied else { return [] }
        if pinned != nil {
            let d = defaultPath
            return [Measured(link: d.link, interface: 0, kind: nil, gateway: d.gateway, ipv4: d.ipv4, ipv6: d.ipv6, isDefault: true)]
        }
        let now = Date().timeIntervalSince1970
        var out = [defaultRoute]
        for kind in [LinkKind.wifi, .wired, .cellular] {
            guard let l = linkPaths[kind], l.link.interface != route.link.interface,
                  measuresLink(kind), linkSettles[kind]?.ready(at: now) == true else { continue }
            out.append(oneLink(l))
        }
        return out
    }

    private enum Destination {
        case address(String)
        /// It sends nothing and says why (spec rules/probe.md, "Results").
        case notSent(Measurements.NotSent)
        /// Nothing to say yet, or not this Link's to measure.
        case skip
    }

    /// Where `probe` goes on `m`. IPv6 needs IPv6 on the Link. IPv4 needs IPv4, or IPv6 that the
    /// OS may translate (464XLAT); a send that then finds no route reports `unreachable`. Through a
    /// VPN, a host the tunnel doesn't route is skipped (spec rules/probe-stats.md).
    private func destination(of probe: Probe, on m: Measured) -> Destination {
        // The OS resolver needs no address (SystemDNS).
        if probe.isSystemDNS { return .address(Probe.system) }
        let address: String
        if probe.isGateway {
            guard let gateway = m.gateway else { return .skip }
            address = gateway
        } else if probe.literalFamily != nil {
            address = probe.host
        } else {
            guard let lookup = resolved[Lookup(host: probe.host, family: probe.family)] else { return .skip }
            guard let found = lookup.address else { return .notSent(.unresolved) }
            address = found
        }
        guard address.contains(":") ? m.ipv6 : m.ipv4 || m.ipv6 else { return .notSent(.unreachable) }
        if m.isDefault, route.vpn, let r = routes[address], r.interface != route.interfaceName { return .skip }
        return .address(address)
    }

    /// Through a VPN, which interface each Probe's address leaves by; checked every 30 s.
    private func refreshRoutes() async {
        guard route.vpn else { return routes = [:] }
        let nowS = Date().timeIntervalSince1970
        let addresses = Set(schedule.compactMap { s -> String? in
            s.probe.literalFamily != nil ? s.probe.host : resolved[Lookup(host: s.probe.host, family: s.probe.family)]?.address
        }).filter { nowS - (routes[$0]?.at ?? -.infinity) >= 30 }
        for a in addresses { routes[a] = (await offPool { Sockets.routeInterface(to: a) }, nowS) }
    }

    /// Resolves the Probes' names that are new or older than 60 s, each in its Probe's `family`.
    private func refreshNames() async {
        let nowS = Date().timeIntervalSince1970
        let due = Set(schedule.map(\.probe).filter(\.needsLookup).map { Lookup(host: $0.host, family: $0.family) })
            .filter { nowS - (resolved[$0]?.at ?? -.infinity) >= Self.lookupEvery }
        guard !due.isEmpty else { return }
        await withTaskGroup(of: (Lookup, String?).self) { lookups in
            for name in due {
                lookups.addTask { (name, await offPool { Sockets.resolve(name.host, family: name.family) }) }
            }
            for await (name, address) in lookups { resolved[name] = (address, nowS) }
        }
    }

    private var settled: Bool { settle.ready(at: Date().timeIntervalSince1970) }

    /// The path has settled and no Pause is open: a Round sent now is recorded.
    private var recording: Bool { settled && !measurements.paused(at: Date().timeIntervalSince1970) }

    /// Waits, up to `limit` seconds, for the path to settle and the Pause after a resume to end.
    private func whenSettled(limit: Double = 15) async -> Bool {
        let end = Date().timeIntervalSince1970 + limit
        while !recording, Date().timeIntervalSince1970 < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
        }
        return recording
    }

    /// One Round of `probes`, which share an interval, on every measured Link at once; each
    /// result belongs to the Link it was sent on.
    private func probeOnce(start: Double, probes: [ScheduledProbe]) async {
        // spec rules/probe-stats.md: no network path, no Probes; the Verdict says Offline.
        // A path that hasn't settled isn't measured yet.
        guard route.satisfied else { return publish() }
        var start = start
        if probes.contains(where: { $0.intervalMs >= Self.slowMs }) {
            // A slow Probe's next Round is far off, so this one waits to be recordable.
            guard await whenSettled() else { return publish() }
            start = max(start, Date().timeIntervalSince1970)
        } else if !settled {
            return publish()
        }
        await refreshNames()
        await refreshRoutes()
        var links = measured
        // A pinned adapter is the one Link measured; the default route isn't another to compare.
        measurements.setActiveLinks(pinned == nil ? links.map(\.link) : [route.link])
        let shared = links.count
        var jobs: [(link: Int, run: ProbeRun)] = []
        var silent: [(link: Link, probe: Probe, why: Measurements.NotSent)] = []
        func send(_ s: ScheduledProbe, on i: Int) {
            let m = links[i]
            switch destination(of: s.probe, on: m) {
            case .address(let address):
                jobs.append((i, ProbeRun(probe: s.probe, address: address, interface: m.interface, kind: m.kind,
                                         timeout: .milliseconds(s.timeoutMs), role: s.role)))
            case .notSent(let why):
                silent.append((m.link, s.probe, why))
            case .skip:
                break
            }
        }
        for i in 0..<shared {
            for s in probes where s.probe.via == nil { send(s, on: i) }
        }
        for s in probes {
            guard let name = s.probe.via else { continue }
            switch via(name) {
            case .link(let m):
                links.append(m)
                send(s, on: links.count - 1)
            case .missing: silent.append((route.link, s.probe, .unreachable))
            case .settling: break
            }
        }
        let sentOn = links
        let runners = runners
        let results = await withTaskGroup(of: (Int, Probe, ProbeOutcome).self) { group in
            for job in jobs {
                group.addTask { (job.link, job.run.probe, await runners.run(job.run)) }
            }
            var out: [(Int, Probe, ProbeOutcome)] = []
            for await result in group { out.append(result) }
            return out
        }
        // A Round the path changed under measured the switch, not the network. One a Pause cut
        // records nothing: Measurements decides that from its start and end.
        let end = Date().timeIntervalSince1970
        if !Task.isCancelled, settled {
            for (i, probe, outcome) in results where sentOn[i].isDefault || stillMeasured(sentOn[i].link) {
                measurements.commit(.init(start: start, end: end, link: sentOn[i].link, probe: probe, outcome: outcome))
            }
            for s in silent {
                measurements.commit(.init(start: start, end: end, link: s.link, probe: s.probe, outcome: .notSent(s.why)))
            }
        }
        publish()
    }

    /// Whether a Link besides the default route is still there and settled.
    private func stillMeasured(_ link: Link) -> Bool {
        let now = Date().timeIntervalSince1970
        return linkPaths.contains { $0.value.link == link && linkSettles[$0.key]?.ready(at: now) == true }
    }

    /// One Round of a `public://` Probe: the two lookups, read together (spec
    /// rules/public-address.md). It succeeds when the reading is anything but `none`.
    private func lookUpPublicAddress(_ s: ScheduledProbe) async {
        guard route.satisfied, await whenSettled() else { return }
        let link = route.link, config = defaults.publicAddress
        let family: IPFamily = s.probe.family == .ip6 ? .ipv6 : .ipv4
        let start = Date().timeIntervalSince1970
        // IPv4 may still answer through NAT64; IPv6 has no way out of an IPv4-only Link.
        guard family == .ipv4 || route.ipv6 else {
            measurements.setPublicAddress(PublicAddressReading(state: .none), family: family, lookedUpOn: link)
            measurements.commit(.init(start: start, end: start, link: link, probe: s.probe, outcome: .notSent(.unreachable)))
            return publish()
        }
        let began = ContinuousClock.now
        let pin = pinned.flatMap(adapter)
        let reading = await PublicAddressLookup.run(family, config, interface: pin?.index ?? 0, kind: pin?.kind)
        let ms = (ContinuousClock.now - began).milliseconds
        guard !Task.isCancelled else { return }
        measurements.setPublicAddress(reading, family: family, lookedUpOn: link)
        measurements.commit(.init(start: start, end: Date().timeIntervalSince1970, link: link, probe: s.probe,
                                  outcome: reading.state == .none ? .failure : .success(ms: ms)))
        publish()
    }

    /// Once per address, off the main actor; a sweep never waits for it.
    private func lookUpNames(_ addrs: [String]) {
        guard defaults.hopTrace.reverseDns else { return }
        for addr in addrs where namesRequested.insert(addr).inserted {
            Task { [weak self] in
                guard let name = await offPool({ Sockets.reverseDNS(addr) }) else { return }
                self?.hopNames[addr] = name
            }
        }
    }

    /// On a new Link the slow Probes run at once: a portal or a new Public Address shows now,
    /// not at their next Round (spec rules/public-address.md).
    private func afterLinkChange() async {
        guard route.satisfied, await whenSettled() else { return }
        let slow = schedule.filter { $0.intervalMs >= Self.slowMs && !$0.probe.scheme.isLocal }
        let timed = slow.filter { $0.probe.scheme != .trace && $0.probe.scheme != .public }
        if !timed.isEmpty { await probeOnce(start: Date().timeIntervalSince1970, probes: timed) }
        for s in slow where s.probe.scheme == .public { await lookUpPublicAddress(s) }
    }

    /// One sweep of a `trace://` Probe, which is also its Round, on one Link: its `via` adapter's,
    /// else the default route's (spec rules/hop-trace.md).
    private func sweepOnce(_ s: ScheduledProbe, start: Double) async {
        guard route.satisfied, settled else { return }
        await refreshNames()
        let on: Measured
        if let name = s.probe.via {
            switch via(name) {
            case .link(let m): on = m
            case .settling: return
            case .missing:
                measurements.commit(.init(start: start, end: start, link: route.link, probe: s.probe, outcome: .notSent(.unreachable)))
                return
            }
        } else {
            guard let m = measured.first else { return }
            on = m
        }
        let link = on.link, interface = on.interface
        let addr: String
        switch destination(of: s.probe, on: on) {
        case .address(let a): addr = a
        case .notSent(let why):
            measurements.commit(.init(start: start, end: start, link: link, probe: s.probe, outcome: .notSent(why)))
            return
        case .skip: return
        }
        // spec rules/hop-trace.md: only over an IP version the path carries natively; through
        // 464XLAT the routers before the translator can't answer.
        guard addr.contains(":") ? on.ipv6 : on.ipv4 else {
            measurements.recordSweep([], probe: s.probe, sentOn: link, start: start, end: start)
            return
        }
        let ttls = measurements.sweepTTLs(s.probe, at: Date().timeIntervalSince1970)
        let timeout = Duration.milliseconds(s.timeoutMs)
        // A sweep whose sends find no route sent nothing: the path can't reach this IP version.
        let results = await withTaskGroup(of: HopResult?.self) { group in
            for ttl in ttls {
                group.addTask {
                    switch await offPool({ Sockets.echo(to: addr, ttl: Int32(ttl), interface: interface, timeout: timeout) }) {
                    case .reply(let from, let kind, let ms):
                        HopResult(ttl: ttl, addr: from, rttMs: ms, reached: kind == .echoReply)
                    case .sendFailed(let e) where noRoute(e):
                        nil
                    case .timeout, .sendFailed:
                        HopResult(ttl: ttl, addr: nil, rttMs: nil, reached: false)
                    }
                }
            }
            var results: [HopResult] = []
            for await r in group { if let r { results.append(r) } }
            return results
        }
        guard !Task.isCancelled, on.isDefault ? settled : stillMeasured(link) else { return }
        measurements.recordSweep(results, probe: s.probe, sentOn: link, start: start, end: Date().timeIntervalSince1970)
        lookUpNames(results.compactMap(\.addr))
    }
}
#endif
