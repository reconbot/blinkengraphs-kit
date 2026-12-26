// Everything measured while the app runs, kept per Link (ADR 0009). The app feeds it events and
// reads one Snapshot per refresh; scheduling, sockets and files stay outside.

public struct Measurements: Sendable {
    /// Why a Probe sent nothing. It then records nothing, so it is not a failure
    /// (spec rules/probe.md, "Results"); the platform shows why outside the Verdict.
    public enum NotSent: String, Sendable, Equatable {
        /// The OS refused to send it, such as Local Network Privacy.
        case denied
        /// Its name doesn't resolve.
        case unresolved
        /// No route for its family on its Link.
        case unreachable
    }

    /// One Round's result, as a runner reports it.
    public enum Outcome: Sendable, Equatable {
        /// `details` are what the Verdict reads of this scheme, such as an HTTP status.
        case success(ms: Double, details: ProbeDetails? = nil)
        /// A timeout or an error, such as a failed TLS handshake.
        case failure
        case notSent(NotSent)
    }

    /// One firing of one Probe on one Link: recorded, or not at all when a Pause cuts it
    /// (spec rules/history.md, "Pauses").
    public struct Round: Sendable {
        /// The Round's whole Unix second, rounded down from `start`.
        public var at: Int { Int(start.rounded(.down)) }
        public var start: Double
        /// When its result arrived.
        public var end: Double
        public var link: Link
        public var probe: Probe
        public var outcome: Outcome

        public init(start: Double, end: Double, link: Link, probe: Probe, outcome: Outcome) {
            self.start = start; self.end = end; self.link = link; self.probe = probe; self.outcome = outcome
        }
    }

    /// What the screen and the report show for the current Link.
    public struct Snapshot: Sendable {
        /// The Verdict shown, in `state`. Empty when Diagnostics is off: there is no Verdict then.
        public var findings: [Finding]
        /// The Verdict's one state (spec rules/verdict-state.md). A platform colors the Verdict
        /// by severity only where `state.isVerdict`.
        public var state: VerdictState
        public var diagnosticsOff: Bool
        /// Probes with an empty window have none (rules/probe-stats.md).
        public var stats: [Probe: ProbeStats]
        public var notSent: [Probe: NotSent]
        public var hops: [Probe: [HopRow]]
        /// Each Probe's results in its stats window, for the shown latency.
        public var window: [Probe: [ProbeResult]]
        /// The captive portal signal (spec rules/verdict.md).
        public var captivePortal: Bool
        public var publicAddress: [IPFamily: PublicAddressReading]
        /// Measuring stopped, or resumed and still settling.
        public var paused: Bool
        public var now: Double
        /// Every active Link, the default-route one first: its own stats and Findings, for the
        /// Networks strip. The Verdict above speaks for the default-route Link only.
        public var links: [LinkState] = []
        /// The rules as the Verdict checked them, before Settling; empty when Diagnostics is off.
        public var walk: [RuleStep] = []
        /// The stats the Verdict read for each role: with more than one reference, the one losing least.
        public var judged: [Role: ProbeStats] = [:]
    }

    /// One active Link's state, judged on its own Probes.
    public struct LinkState: Sendable {
        public var link: Link
        public var stats: [Probe: ProbeStats]
        public var findings: [Finding]
    }

    private let defaults: Defaults
    public private(set) var history: History
    private var traces: [Link: [Probe: HopTrace]] = [:]
    private var plans: [Link: [Probe: HopSweepPlan]] = [:]
    public private(set) var link = Link(interface: "none", gateway: nil)
    /// The Links that are up, by the adapter name a Probe's `via` takes.
    private var adapters: [String: Link] = [:]
    /// Every Link being measured, in the order the app ranks them; the default-route one too.
    private var active: [Link] = []
    private var pathUp = true
    private var viaVPN = false
    private var viaMissing: String?
    private var osCaptivePortal = false
    /// The highest recent upload rate, which the platform reads from its `net` Probe.
    private var uploadPeakBps = 0.0
    // These describe the current Link only and reset when it changes.
    private var notSent: [Probe: NotSent] = [:]
    private var publicAddress: [IPFamily: PublicAddressReading] = [:]
    /// The details of each Probe's last successful result. A network Probe's are the current
    /// Link's; a local Probe's outlive Link changes.
    private var last: [Probe: ProbeDetails] = [:]
    /// The Probes running, in Diagnostics' role order and then the groups'. History for
    /// anything else stays out of the snapshot.
    public private(set) var schedule: [ScheduledProbe]
    private var diagnostics: Diagnostics
    /// A Pause that has begun and not ended: measuring is stopped.
    private var pauseBegan: Double?
    /// How long after measuring resumes the network is given to become usable.
    public let settle: Double
    private var machine = VerdictMachine()
    /// Settling's clock at the last `judge`.
    private var judgedAt = 0.0
    /// `resume` has run: before that nothing is measured, which is a Pause (CONTEXT.md, Pause).
    private var started = false
    /// Unix seconds: a Round from before this describes another moment or another network, so it
    /// is no evidence (spec rules/verdict-state.md, "Input").
    private var evidenceFrom = -Double.infinity
    /// Each rule's stretch in the settled Verdict (spec rules/episodes.md). The platform
    /// stores them beside Raw and hands them back with `restoreEpisodes`.
    public private(set) var episodes = Episodes()

    /// `history` seeds what was measured before, as demo data does; nil starts empty.
    public init(defaults: Defaults, settle: Double, history: History? = nil) {
        self.defaults = defaults
        self.settle = settle
        self.history = history ?? History(defaults: defaults)
        diagnostics = defaults.diagnostics
        schedule = []
        setConfig(defaults.probeConfig)
    }

    /// After the user edits Diagnostics or a group. History of removed Probes is kept but not
    /// shown. `supports` drops Probes this platform can't run.
    public mutating func setConfig(_ config: ProbeConfig, supports: (Probe) -> Bool = { _ in true }) {
        diagnostics = config.diagnostics
        schedule = config.schedule(maxTimeoutMs: defaults.maxTimeoutMs, supports: supports)
        let running = Set(schedule.map(\.probe))
        notSent = notSent.filter { running.contains($0.key) }
        last = last.filter { running.contains($0.key) }
        history.setGrace(schedule.map(\.graceSeconds).max() ?? 0)
    }

    public func scheduled(_ probe: Probe) -> ScheduledProbe? { schedule.first { $0.probe == probe } }

    /// Returns whether the Link changed. `viaMissing` names the adapter Diagnostics' `via`
    /// asks for when it is absent.
    @discardableResult
    public mutating func setPath(link: Link, up: Bool, viaVPN: Bool, viaMissing: String? = nil,
                                 captivePortal: Bool = false, at t: Double? = nil) -> Bool {
        let returned = (up && !pathUp) || (viaMissing == nil && self.viaMissing != nil)
        if let t, returned || link != self.link { evidenceFrom = max(evidenceFrom, t) }
        pathUp = up
        self.viaVPN = viaVPN
        self.viaMissing = viaMissing
        osCaptivePortal = captivePortal
        if let t { history.route(at: Int(t.rounded(.down)), link: up ? link : nil) }
        guard link != self.link else { return false }
        self.link = link
        // One set to an adapter isn't on this Link.
        notSent = notSent.filter { $0.key.via != nil }
        publicAddress = [:]
        last = last.filter { $0.key.scheme.isLocal }
        return true
    }

    /// The Links that are up, by adapter name: where a Probe with `via` runs. An app names
    /// adapters one way throughout (spec rules/probe.md, "Parameters").
    public mutating func setAdapters(_ up: [String: Link]) {
        guard up != adapters else { return }
        let before = adapters
        adapters = up
        notSent = notSent.filter { p, _ in p.via.map { before[$0] == up[$0] } ?? true }
    }

    /// The Link `probe` runs on: its `via` adapter's, else the followed one. Nil while its
    /// adapter isn't up: it never falls back to another.
    public func link(of probe: Probe) -> Link? { probe.via.map { adapters[$0] } ?? link }

    // MARK: - Pauses

    /// Measuring stops: the app went to the background.
    public mutating func pause(at t: Double) {
        if pauseBegan == nil { pauseBegan = t }
    }

    /// Measuring resumes at `t`. The Pause ends a settle time later. With no Pause open, as at
    /// launch, the Pause is the launch itself: "not yet started" (CONTEXT.md, Pause).
    /// After a wake the Wake Delay replaces the settle time.
    public mutating func resume(at t: Double, after resume: Pause.Resume = .other) {
        let begin = pauseBegan ?? t
        pauseBegan = nil
        let delay = Pause.delay(after: resume, settle: settle, wakeDelay: Double(defaults.history.wakeDelayS))
        history.add(Pause(begin: begin, end: t + delay))
        started = true
        evidenceFrom = t + delay
    }

    /// On launch, the stretch after the newest record restored from disk was a kill; with
    /// nothing restored, the Pause begins at the launch. `resume` ends it.
    public mutating func restore(_ restored: History, launch: Double) {
        history = restored
        history.setGrace(schedule.map(\.graceSeconds).max() ?? 0)
        pauseBegan = Pause.atLaunch(newestAt: restored.newestAt, launch: launch, settle: 0)?.begin
    }

    /// Episodes read back from disk at launch; one open at a kill closes where it last showed.
    public mutating func restoreEpisodes(_ stored: [Episode]) { episodes = Episodes(restoring: stored) }

    private var pauses: [Pause] {
        history.pauses + (pauseBegan.map { [Pause(begin: $0, end: .infinity)] } ?? [])
    }

    /// Whether `t` is in a Pause, the settle time included.
    public func paused(at t: Double) -> Bool { pauses.contains { $0.begin <= t && t < $0.end } }

    // MARK: - Results

    /// Records a Round on the Link it was sent on, unless a Pause cut it. Returns whether it recorded.
    @discardableResult
    public mutating func commit(_ round: Round) -> Bool {
        guard !Pause.cuts(start: round.start, end: round.end, pauses) else { return false }
        let own = link(of: round.probe)
        let current = own == round.link
        let rtt: Double?
        switch round.outcome {
        case .notSent(let why):
            // With its adapter gone it has no Link, and that is what it has to say.
            if current || own == nil { notSent[round.probe] = why }
            return true
        case .success(let ms, let details):
            rtt = ms
            if current, let details { last[round.probe] = details }
        case .failure:
            rtt = nil
        }
        if current { notSent[round.probe] = nil }
        history.record(HistoryKey(link: round.link, probe: round.probe), RawResult(at: round.at, rttMs: rtt.map(RTT.recorded)))
        return true
    }

    /// A local Probe's successful read: the Metrics the Local rules judge. A failed read
    /// reports nothing, so the last successful one stands.
    public mutating func setLast(_ details: ProbeDetails, of probe: Probe) { last[probe] = details }

    /// Records one value of a local Probe's series, such as `cpu://#busy`, on the current Link,
    /// unless a Pause covers `at`. Returns whether it recorded. The platform maps its Metrics
    /// to series (spec rules/probe.md, "Schemes"); a series the scheme doesn't yield is refused.
    @discardableResult
    public mutating func recordLocal(_ probe: Probe, series: String, value: Double, at: Double) -> Bool {
        guard probe.scheme.isLocal, probe.scheme.series.contains(series), value.isFinite, !paused(at: at) else { return false }
        history.record(HistoryKey(link: .local, probe: probe, series: series),
                       RawResult(at: Int(at.rounded(.down)), rttMs: value))
        return true
    }

    public mutating func setUploadPeak(_ bps: Double) { uploadPeakBps = bps }

    /// The TTLs the next sweep of `probe` sends on its Link (rules/hop-trace.md).
    public mutating func sweepTTLs(_ probe: Probe, at: Double) -> ClosedRange<Int> {
        let cfg = defaults.hopTrace, link = link(of: probe) ?? link
        var plan = plans[link]?[probe] ?? HopSweepPlan(maxTtl: cfg.maxTtl, fullSweepEveryS: Double(cfg.fullSweepEveryS))
        let ttls = plan.ttls(at: at, pathLength: traces[link]?[probe]?.pathLength)
        plans[link, default: [:]][probe] = plan
        return ttls
    }

    /// One sweep's results, in any order: the hop table's rows, and the `trace://` Probe's
    /// Round, a success when its host answered. A sweep that sent nothing is `[]`.
    @discardableResult
    public mutating func recordSweep(_ results: [HopResult], probe: Probe, sentOn link: Link, start: Double, end: Double) -> Bool {
        guard !results.isEmpty else {
            return commit(Round(start: start, end: end, link: link, probe: probe, outcome: .notSent(.unreachable)))
        }
        guard !Pause.cuts(start: start, end: end, pauses) else { return false }
        var trace = traces[link]?[probe] ?? HopTrace(
            hopWindow: defaults.hopTrace.hopWindow, latencyWindow: defaults.hopTrace.latencyWindow)
        trace.record(sweep: results.map { r in
            var r = r
            r.rttMs = r.rttMs.map(RTT.recorded)
            return r
        })
        traces[link, default: [:]][probe] = trace
        let outcome = HopTrace.roundRTT(results).map { Outcome.success(ms: $0) } ?? .failure
        return commit(Round(start: start, end: end, link: link, probe: probe, outcome: outcome))
    }

    /// A reading made on a Link we've since left says nothing about this one.
    public mutating func setPublicAddress(_ reading: PublicAddressReading, family: IPFamily, lookedUpOn link: Link) {
        if link == self.link { publicAddress[family] = reading }
    }

    /// The Links being measured now, ranked: the first non-tunnel one carries a VPN's tunnel.
    public mutating func setActiveLinks(_ links: [Link]) { active = links }

    /// Still measuring, with nothing else recorded since the last save: so a kill's Pause
    /// begins here, not at the last result.
    public mutating func mark(at t: Double) { history.mark(at: Int(t.rounded(.down))) }

    /// What changed since the last call, for storage.
    public mutating func takeUnsaved() -> [HistoryRecord] { history.takeUnsaved() }

    /// Writes the Archive Rows whose steps have ended, and applies retention.
    public mutating func advance(now: Double) {
        history.advance(now: Int(now.rounded(.down)))
        // Episodes are kept as long as A3 keeps a day (spec rules/episodes.md, "Keeping").
        if let a3 = defaults.history.archives.last {
            episodes.retain(after: Int(now.rounded(.down)) - a3.rows * a3.stepS)
        }
    }

    // MARK: - Settling

    /// Runs the rules and the Verdict's state machine: once each Diagnostics interval while
    /// measuring (spec rules/verdict.md, "Settling"). `clock` is seconds on a clock that only moves
    /// forward, so a wall-clock change can't stretch or cut a hold; `now` is Unix seconds, for
    /// Episodes.
    public mutating func judge(now: Double, clock: Double) {
        let current = reading(now: now)
        judgedAt = clock
        let shown = machine.run(at: clock, current.input, timing: defaults.verdict)
        switch machine.state {
        case .off, .paused: episodes.pause()
        case .offline, .checking, .judged: episodes.observe(at: Int(now.rounded(.down)), shown: shown, link: link.interface)
        }
    }

    /// Judges `now` as if it had lasted `sustain_s`: for fixtures and demos, which show one moment.
    public mutating func judgeSettled(now: Double) {
        judge(now: now, clock: judgedAt)
        judge(now: now, clock: judgedAt + defaults.verdict.sustainS)
    }

    // MARK: - Reading

    /// Runs a copy of the state machine at the last `judge`'s clock: a Pause, a lost path or a new
    /// Link shows at once, while Settling's time passes only in `judge`.
    public func snapshot(now: Double) -> Snapshot {
        let current = reading(now: now)
        var machine = machine
        let findings = machine.run(at: judgedAt, current.input, timing: defaults.verdict)
        let on = diagnostics.enabled
        let links = ([link] + active.filter { $0 != link }).map { l -> LinkState in
            if l == link { return LinkState(link: l, stats: current.stats, findings: findings) }
            // The same states as the Verdict's, without Settling: "All clear" needs a result here too.
            let own = stats(on: l, now: now).stats
            let measured = members(own).filter { $0.stat != nil }
            let findings: [Finding] = switch machine.state {
            case .off: []
            case .paused: findings
            case .offline, .checking, .judged:
                measured.contains { $0.role == .gateway || $0.role.isInternet }
                    ? Verdict.evaluate(VerdictInput(diagnostics: measured)) : [VerdictState.checking.finding!]
            }
            return LinkState(link: l, stats: own, findings: findings)
        }
        var hops: [Probe: [HopRow]] = [:]
        for s in schedule where s.probe.scheme == .trace {
            hops[s.probe] = link(of: s.probe).flatMap { traces[$0]?[s.probe]?.table }
        }
        return Snapshot(findings: findings, state: machine.state, diagnosticsOff: !on, stats: current.stats, notSent: notSent,
                        hops: hops,
                        window: current.window, captivePortal: on && current.rules.portalSignal, publicAddress: publicAddress,
                        paused: paused(at: now), now: now, links: links,
                        walk: Verdict.walk(current.rules, state: machine.state, evidence: current.input.evidence,
                                           members: schedule.compactMap { s in s.role.map { .init(role: $0, probe: s.probe) } }),
                        judged: Dictionary(uniqueKeysWithValues: current.rules.diagnostics.compactMap { m in m.stat.map { (m.role, $0) } }))
    }

    /// What the rules and the state machine read at `now`.
    private struct Reading {
        var stats: [Probe: ProbeStats]
        var window: [Probe: [ProbeResult]]
        var rules: VerdictInput
        var input: VerdictMachine.Input
    }

    private func reading(now: Double) -> Reading {
        let (stats, window) = stats(on: link, now: now)
        var members = self.members(stats)
        // Set back, the wall clock would put every new Round before `evidenceFrom`.
        let from = evidenceFrom > now + 1 && !paused(at: now) ? -.infinity : evidenceFrom
        func fresh(_ window: [Probe: [ProbeResult]], _ judges: (Role) -> Bool) -> Bool {
            schedule.contains { s in
                s.role.map(judges) == true && window[s.probe]?.contains { $0.at >= from } == true
            }
        }
        var evidence = fresh(window) { $0 == .gateway || $0.isInternet }
        // A tunnel has no Gateway: the Gateway is that of the Link carrying it (spec
        // rules/probe.md, "Hosts"), so that Link's Gateway Probe speaks for the LAN.
        if viaVPN, !members.contains(where: { $0.role == .gateway }),
           let carrier = active.first(where: { $0 != link && $0.gateway != nil }) {
            let carried = self.stats(on: carrier, now: now)
            members = self.members(carried.stats).filter { $0.role == .gateway } + members
            evidence = evidence || fresh(carried.window) { $0 == .gateway }
        }
        let judged = schedule.contains { $0.role.map { $0 == .gateway || $0.isInternet } == true }
        let rules = VerdictInput(diagnostics: members, uploadPeakBps: uploadPeakBps, viaVPN: viaVPN,
                                 captivePortal: osCaptivePortal)
        let input = VerdictMachine.Input(
            diagnosticsOn: diagnostics.enabled, paused: !started || paused(at: now),
            offline: pathUp ? viaMissing.map { "\($0) not connected" } : "No network connection",
            link: link, evidence: evidence || !judged || osCaptivePortal, firing: Verdict.evaluate(rules).filter { $0.rule != nil })
        return Reading(stats: stats, window: window, rules: rules, input: input)
    }

    /// The Verdict's input: the Diagnostics members it reads, in role order. A network member
    /// carries its stats; a local member and the Captive-portal member their last details. The
    /// Hop Trace and Public Address members feed the Panel, not the Verdict.
    private func members(_ stats: [Probe: ProbeStats]) -> [VerdictInput.Member] {
        let all = schedule.compactMap { s -> VerdictInput.Member? in
            guard let role = s.role else { return nil }
            // As written: `via` is Diagnostics', and `net://auto` keeps its name.
            let url = role.isInternet ? s.probe.with(via: nil) : diagnostics.member(role)?.entry.url ?? s.probe
            switch role {
            case .gateway, .icmpIP4, .icmpIP6, .httpsIP4, .httpsIP6, .systemDNS, .directDNS:
                return stats[s.probe].map { VerdictInput.Member(role: role, url: url, stat: $0) }
            case .captivePortal, .cpu, .memory, .disk, .net:
                return last[s.probe].map { VerdictInput.Member(role: role, url: url, last: $0) }
            case .traceIP4, .traceIP6, .publicIP4, .publicIP6:
                return nil
            }
        }
        // One per role. Its references run side by side, and the internet works if any answers.
        return all.reduce(into: []) { kept, m in
            guard let i = kept.firstIndex(where: { $0.role == m.role }) else { return kept.append(m) }
            if let loss = m.stat?.loss, let best = kept[i].stat?.loss, loss < best { kept[i] = m }
        }
    }

    /// `link`'s Probes, with the followed Link's those set to an adapter, each on its own Link.
    private func stats(on link: Link, now: Double) -> (stats: [Probe: ProbeStats], window: [Probe: [ProbeResult]]) {
        var stats: [Probe: ProbeStats] = [:], window: [Probe: [ProbeResult]] = [:]
        for s in schedule where !s.probe.scheme.isLocal {
            guard let on = s.probe.via == nil ? link : self.link(of: s.probe), on == link || link == self.link else { continue }
            let windowS = s.windowSeconds(recent: Double(defaults.history.recentWindowS))
            let latencyS = s.windowSeconds(recent: Double(defaults.history.latencyWindowS))
            let raw = history.results(HistoryKey(link: on, probe: s.probe), after: Int.min, through: Int(now))
            let results = raw.map { ProbeResult(at: Double($0.at), rttMs: $0.rttMs) }
            if let st = ProbeStats.of(results, now: now, windowSeconds: windowS, latencySeconds: latencyS,
                                      rawSeconds: Double(history.rawSeconds)) {
                stats[s.probe] = st
                window[s.probe] = results.filter { $0.at > now - windowS }
            }
        }
        return (stats, window)
    }
}
