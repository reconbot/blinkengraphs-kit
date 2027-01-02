// Darwin only: Network.framework, BSD sockets and dnssd. On Linux this file builds empty, so
// BlinkengraphsCore's tests still run there.
#if canImport(Network)
import BlinkengraphsCore
import Foundation
import Observation

/// Runs the scheduled network Probes, feeds their results to `Measurements`, keeps History on
/// disk and publishes one snapshot per refresh. The app owns the path watchers and reports to
/// `apply`; local schemes (`cpu://` and the rest) are the app's to sample, through `recordLocal`.
/// Moved from the iOS Monitor so both Apple apps measure the same way (ADR 0007). `ProbeRoutes`
/// decides which Link each Probe goes out on (ADR 0011); this sends, times and stores.
@MainActor @Observable
public final class ProbeEngine {
    /// Observed: each write re-renders, so it changes once per refresh.
    public private(set) var snapshot: Measurements.Snapshot
    /// The Followed Adapter's: the default route, or the adapter Diagnostics' `via` pins.
    public var route: RoutePath { routes.followed }
    /// Hop names by address, from reverse DNS (spec rules/hop-trace.md, "Names").
    public private(set) var hopNames: [String: String] = [:]
    public private(set) var now = Date().timeIntervalSince1970
    public private(set) var schedule: [ScheduledProbe]
    /// Every working Link by kind, the default-route one included. Its kind's name is what a
    /// Probe's `via` takes (spec rules/probe.md, "Parameters").
    public var linkPaths: [LinkKind: LinkPath] { routes.linkPaths }
    private var routes: ProbeRoutes

    /// Whether to measure a working Link besides the default route; iOS asks before cellular.
    @ObservationIgnored public var measuresLink: @MainActor (LinkKind) -> Bool = { _ in true }

    public var history: History { measurements.history }
    /// Each rule's stretch in the settled Verdict, for Recent events (spec rules/episodes.md).
    public var episodes: Episodes { measurements.episodes }

    @ObservationIgnored private var measurements: Measurements
    @ObservationIgnored private let store: HistoryStore?
    @ObservationIgnored private var loaded = false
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
    @ObservationIgnored private var wasSatisfied = true
    /// Which interface the OS routes each address through, for a VPN's split tunnel.
    @ObservationIgnored private var tunnelRoutes: [String: (interface: String?, at: Double)] = [:]
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// A Probe this slow doesn't wait for its next Round after a network change: the
    /// Captive-portal and Public Address members run again at once.
    public static let slowMs = 10_000

    /// `supports` drops the Probes this app can't send; `resumeSettle` is how much longer the
    /// Pause lasts after a resume (spec rules/history.md, "Pauses"). Without a `store`, History lives
    /// in memory and ends with the process.
    public init(defaults: Defaults, config: ProbeConfig, store: HistoryStore?, resumeSettle: Double,
                supports: @escaping (Probe) -> Bool = { _ in true }) {
        self.defaults = defaults
        self.config = config
        self.store = store
        self.supports = supports
        routes = ProbeRoutes(via: config.diagnostics.via)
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
        pathSeen = false
        resolved = [:]
        routes.start(at: Date().timeIntervalSince1970)
        measurements.setAdapters([:])
        measurements.setAdapters(routes.adapters)
        if routes.reported { follow() }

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
        routes.via = config.diagnostics.via
        if !tasks.isEmpty {
            halt(keepingPaths: true)
            start()
        }
        publish()
    }

    /// Stops measuring. A Round still in flight is cut by this Pause and records nothing. The
    /// returned save writes the Pause to disk; iOS keeps itself alive until it ends, since it may
    /// end a suspended app without running any more of its code.
    @discardableResult
    public func stop() -> Task<Void, Never> { halt(keepingPaths: false) }

    @discardableResult
    private func halt(keepingPaths: Bool) -> Task<Void, Never> {
        tasks.forEach { $0.cancel() }
        tasks = []
        routes.stop(keepingPaths: keepingPaths)
        let now = Date().timeIntervalSince1970
        measurements.pause(at: now)
        measurements.mark(at: now)
        let records = measurements.takeUnsaved()
        let episodes = measurements.episodes.list
        let store = store
        publish()
        return Task {
            await store?.append(records, now: Int(now))
            await store?.saveEpisodes(episodes)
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
        if routes.report(state, at: Date().timeIntervalSince1970) { follow() }
    }

    /// One kind's working Link, or nil when that kind has none.
    public func apply(_ kind: LinkKind, _ l: LinkPath?) {
        let followedChanged = routes.report(kind, l, at: Date().timeIntervalSince1970)
        guard routes.measuring else { return }
        measurements.setAdapters(routes.adapters)
        if followedChanged { follow() }
    }

    /// Takes up the Link Diagnostics follows now.
    private func follow() {
        let state = route, missing = routes.missing
        let changed = measurements.setPath(link: state.link, up: state.satisfied || missing != nil, viaVPN: state.vpn,
                                           viaMissing: missing, at: Date().timeIntervalSince1970)
        // Names are looked up again whenever the Link changes (spec rules/probe.md, "Names"), and
        // when a path returns: a Probe on another Link may have asked while there was none.
        if changed || state.satisfied != wasSatisfied { resolved = [:] }
        wasSatisfied = state.satisfied
        // The first report after measuring began is covered by every Probe's first Round.
        if changed, pathSeen { Task { [weak self] in await self?.afterLinkChange() } }
        pathSeen = true
        publish()
    }

    /// Restores History and Episodes from disk once, at launch: a kill leaves a Pause from the
    /// newest record to now. Steps that ended while the app was away are written, then the Archive
    /// file is rewritten to what retention keeps. History that crashes this twice in a row is deleted.
    private func load() async {
        guard !loaded else { return }
        guard let store else { return loaded = true }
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
        await store?.append(records, now: Int(now))
        await store?.saveEpisodes(measurements.episodes.list)
        await store?.prune(rawCutoff: measurements.history.rawCutoff(now: Int(now)))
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

    /// Through a VPN, which interface each Probe's address leaves by; checked every 30 s.
    private func refreshRoutes() async {
        guard routes.tunnel != nil else { return tunnelRoutes = [:] }
        let nowS = Date().timeIntervalSince1970
        let addresses = Set(schedule.compactMap { address(of: $0.probe) }).filter { nowS - (tunnelRoutes[$0]?.at ?? -.infinity) >= 30 }
        for a in addresses { tunnelRoutes[a] = (await offPool { Sockets.routeInterface(to: a) }, nowS) }
    }

    /// The address `probe` is sent to: its own, or the one its name last resolved to. Nil before
    /// the first lookup, for a name without one, and for `gateway`.
    public func address(of probe: Probe) -> String? {
        probe.literalFamily != nil ? probe.host : resolved[Lookup(host: probe.host, family: probe.family)]?.address
    }

    /// Resolves the names of `probes` that are new or older than 60 s, each in its Probe's `family`.
    private func refreshNames(_ probes: [Probe]) async {
        let nowS = Date().timeIntervalSince1970
        let due = Set(probes.filter(\.needsLookup).map { Lookup(host: $0.host, family: $0.family) })
            .filter { nowS - (resolved[$0]?.at ?? -.infinity) >= Self.lookupEvery }
        guard !due.isEmpty else { return }
        await withTaskGroup(of: (Lookup, String?).self) { lookups in
            for name in due {
                lookups.addTask { (name, await offPool { Sockets.resolve(name.host, family: name.family) }) }
            }
            for await (name, address) in lookups { resolved[name] = (address, nowS) }
        }
    }

    /// Waits, up to `limit` seconds, for the Links `probes` go out on to settle and the Pause after
    /// a resume to end. Returns whether a Round sent now is recorded.
    private func whenSettled(_ probes: [ScheduledProbe], limit: Double = 15) async -> Bool {
        func waiting(_ now: Double) -> Bool { routes.settling(probes, at: now) || measurements.paused(at: now) }
        let end = Date().timeIntervalSince1970 + limit
        while waiting(Date().timeIntervalSince1970), Date().timeIntervalSince1970 < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
        }
        return !Task.isCancelled && !measurements.paused(at: Date().timeIntervalSince1970)
    }

    /// What a Round of `probes` begun at `start` sends, their names and tunnel routes looked up.
    private func plan(_ probes: [ScheduledProbe], start: Double) async -> ProbeRoutes.Round {
        // With no Link to go out on, a name isn't asked: the answer would say nothing.
        await refreshNames(probes.map(\.probe).filter { !routes.legs(of: $0, at: start, measures: measuresLink).isEmpty })
        await refreshRoutes()
        return routes.round(probes, at: start, measures: measuresLink) { probe in
            guard let found = resolved[Lookup(host: probe.host, family: probe.family)] else { return .unknown }
            return found.address.map { .found($0) } ?? .unresolved
        } tunnelCarries: { address in
            tunnelRoutes[address].map { $0.interface == routes.tunnel } ?? true
        }
    }

    private func commit(_ silent: [ProbeRoutes.Round.Silent], start: Double, end: Double) {
        for s in silent {
            measurements.commit(.init(start: start, end: end, link: s.link, probe: s.probe, outcome: .notSent(s.why)))
        }
    }

    /// One Round of `probes`, which share an interval, on every measured Link at once; each
    /// result belongs to the Link it was sent on.
    private func probeOnce(start: Double, probes: [ScheduledProbe]) async {
        var start = start
        if probes.contains(where: { $0.intervalMs >= Self.slowMs }) {
            // A slow Probe's next Round is far off, so this one waits to be recordable.
            guard await whenSettled(probes) else { return publish() }
            start = max(start, Date().timeIntervalSince1970)
        }
        let round = await plan(probes, start: start)
        if route.satisfied { measurements.setActiveLinks(routes.links(at: start, measures: measuresLink)) }
        let runners = runners
        let results = await withTaskGroup(of: (ProbeRoutes.Round.Send, ProbeOutcome).self) { group in
            for send in round.sends {
                let run = ProbeRun(probe: send.scheduled.probe, address: send.address, interface: send.leg.interface,
                                   kind: send.leg.kind, timeout: .milliseconds(send.scheduled.timeoutMs), role: send.scheduled.role)
                group.addTask { (send, await runners.run(run)) }
            }
            var out: [(ProbeRoutes.Round.Send, ProbeOutcome)] = []
            for await result in group { out.append(result) }
            return out
        }
        // One a Pause cut records nothing: Measurements decides that from its start and end.
        let end = Date().timeIntervalSince1970
        if !Task.isCancelled {
            let beyond = Set(results.compactMap { send, outcome -> Link? in
                guard !send.scheduled.probe.isGateway, case .success = outcome else { return nil }
                return send.leg.link
            })
            for (send, sent) in results where routes.stands(send.leg, at: end) {
                let probe = send.scheduled.probe
                let refused = probe.isGateway && probe.scheme == .icmp && sent == .notSent(.denied)
                let outcome = refused ? Gateway.refusedPing(repliesBeyond: beyond.contains(send.leg.link)) : sent
                measurements.commit(.init(start: start, end: end, link: send.leg.link, probe: probe, outcome: outcome))
            }
            commit(round.silent, start: start, end: end)
        }
        publish()
    }

    /// The Public Address now, when the person asks, not at its next Round. Returns once it is in.
    public func lookUpPublicAddressNow() async {
        guard running, route.satisfied else { return }
        let asked = schedule.filter { $0.probe.scheme == .public }.map { s in Task { await lookUpPublicAddress(s) } }
        for task in asked { await task.value }
    }

    /// One Round of a `public://` Probe: the two lookups, read together (spec
    /// rules/public-address.md). It succeeds when the reading is anything but `none`.
    private func lookUpPublicAddress(_ s: ScheduledProbe) async {
        guard await whenSettled([s]),
              let leg = routes.legs(of: s.probe, at: Date().timeIntervalSince1970, measures: measuresLink).first else { return }
        let link = leg.link, config = defaults.publicAddress
        let family: IPFamily = s.probe.family == .ip6 ? .ipv6 : .ipv4
        let start = Date().timeIntervalSince1970
        // IPv4 may still answer through NAT64; IPv6 has no way out of an IPv4-only Link.
        guard family == .ipv4 || leg.ipv6 else {
            measurements.setPublicAddress(PublicAddressReading(state: .none), family: family, lookedUpOn: link)
            measurements.commit(.init(start: start, end: start, link: link, probe: s.probe, outcome: .notSent(.unreachable)))
            return publish()
        }
        let began = ContinuousClock.now
        let reading = await PublicAddressLookup.run(family, config, interface: leg.interface, kind: leg.kind)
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
        for addr in addrs where namesRequested.count < HopName.maxLookups && namesRequested.insert(addr).inserted {
            Task { [weak self] in
                guard let name = await offPool({ Sockets.reverseDNS(addr) }) else { return }
                self?.hopNames[addr] = name
            }
        }
    }

    /// On a new Link the slow Probes run at once: a portal or a new Public Address shows now,
    /// not at their next Round (spec rules/public-address.md).
    private func afterLinkChange() async {
        guard route.satisfied else { return }
        let slow = schedule.filter { $0.intervalMs >= Self.slowMs && !$0.probe.scheme.isLocal }
        let timed = slow.filter { $0.probe.scheme != .trace && $0.probe.scheme != .public }
        if !timed.isEmpty { await probeOnce(start: Date().timeIntervalSince1970, probes: timed) }
        for s in slow where s.probe.scheme == .public { await lookUpPublicAddress(s) }
    }

    /// One sweep of a `trace://` Probe, which is also its Round, on one Link: its `via` adapter's,
    /// else the default route's (spec rules/hop-trace.md).
    private func sweepOnce(_ s: ScheduledProbe, start: Double) async {
        let round = await plan([s], start: start)
        commit(round.silent, start: start, end: start)
        guard let send = round.sends.first else { return }
        let on = send.leg, addr = send.address
        let link = on.link, interface = on.interface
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
        guard !Task.isCancelled, routes.stands(on, at: Date().timeIntervalSince1970) else { return }
        measurements.recordSweep(results, probe: s.probe, sentOn: link, start: start, end: Date().timeIntervalSince1970)
        lookUpNames(results.compactMap(\.addr))
    }
}
#endif
