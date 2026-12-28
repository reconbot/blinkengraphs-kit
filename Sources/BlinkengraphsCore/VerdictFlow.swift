// rules/verdict.md as one flow: a list of rules, walked in order. Each gives its outcome, the
// Finding when it fires, and where the walk goes next. The Verdict and the Panel's rule walk are
// two readings of the same run, so they can't disagree.
import Foundation

/// One step of the Verdict's walk, with the numbers it compared. The steps and their order never
/// change, so an app can draw them as a fixed flow chart and light the way the walk took.
public struct RuleStep: Equatable, Identifiable, Sendable {
    public enum ID: Sendable, CaseIterable {
        case measuring, connection, evidence
        case gateway, lan, signIn, families
        case internet, ping, isp, hosts, upload
        case dns
        case cpu, memory, disk
    }

    /// Where the walk goes when the step fires.
    public enum Exit: Sendable {
        /// The next step, as when it passes.
        case next
        /// Past the other Internet steps, to DNS: they are exclusive, the first to fire decides.
        case dns
        /// Straight to the Verdict: nothing more about the network or DNS can be judged.
        case verdict
    }

    public enum Outcome: Sendable {
        /// Checked, and nothing wrong.
        case passed
        /// Not checked: an earlier Internet step decided, or what it needs wasn't measured.
        case skipped
        /// Not checked: the walk ended before it.
        case unreached
        /// Checked, and it gave a Finding.
        case fired
    }

    /// A Diagnostics member the rule reads, for the Panel to draw under it.
    public struct Read: Equatable, Sendable {
        public var role: Role
        public var probe: Probe
        public init(role: Role, probe: Probe) { self.role = role; self.probe = probe }
    }

    public var id: ID
    public var exit: Exit
    public var outcome: Outcome
    public var check: String
    public var detail: String
    /// In role order.
    public var reads: [Read]
    /// What it found, when it fired.
    public var finding: Finding?

    init(_ id: ID, _ check: String, exit: Exit, _ outcome: Outcome, _ detail: String, reads: [Read] = [], finding: Finding? = nil) {
        self.id = id; self.check = check; self.exit = exit; self.outcome = outcome
        self.detail = detail; self.reads = reads; self.finding = finding
    }
}

/// A network member with its stats.
private struct Measured {
    var role: Role
    var host: String
    /// The member's URL as written, which a step's detail names.
    var url: String
    var stat: ProbeStats
    /// A Gateway or Internet member only counts once it has a baseline or has recorded loss.
    var counts: Bool { stat.baselineMs != nil || stat.loss > 0 }
    /// Loss as shown, a whole percent, so a fraction can't flip which member a headline names.
    var shown: Int { Int((stat.loss * 100).rounded()) }
    var lost: String { "\(url) \(Verdict.pct(stat.loss))" }
}

/// What the rules read. `internet` narrows to the working family when the other is broken.
private struct Facts {
    let input: VerdictInput
    let gateway: [Measured]
    var internet: [Measured]

    init(_ input: VerdictInput) {
        self.input = input
        gateway = Self.members(input) { $0 == .gateway }.filter(\.counts)
        internet = Self.members(input, \.isInternet).filter(\.counts)
    }

    static func members(_ input: VerdictInput, _ keep: (Role) -> Bool) -> [Measured] {
        input.diagnostics.compactMap { m in
            keep(m.role) ? m.stat.map { Measured(role: m.role, host: m.url.host, url: m.url.url, stat: $0) } : nil
        }
    }

    func member(_ role: Role) -> Measured? { Self.members(input) { $0 == role }.first }

    var vpn: Bool { input.viaVPN }
    /// Through a VPN, what would blame the ISP is the tunnel or its exit.
    var blame: FaultDomain { vpn ? .vpn : .isp }
    var gatewayLoss: Double { gateway.map(\.stat.loss).max() ?? 0 }
    /// Rule 2 fires.
    var lanUnstable: Bool { gatewayLoss >= 0.05 && !gatewayIgnoresPing }
    /// Pings through the Gateway arrive, so it only ignores its own (spec rules/verdict.md, "A Gateway that ignores ping").
    var gatewayIgnoresPing: Bool {
        if gatewayLoss >= 1, internet.contains(where: { $0.stat.loss < 0.5 }) { return true }
        let icmp = internet.filter { $0.role == .icmpIP4 || $0.role == .icmpIP6 }
        let https = internet.filter { $0.role == .httpsIP4 || $0.role == .httpsIP6 }
        // HTTPS resends what is lost, so it speaks only where ping can't.
        let filtered = icmp.allSatisfy { $0.stat.loss >= 0.5 } && https.contains { $0.stat.loss < 0.05 }
        guard let far = (icmp.isEmpty || filtered ? https : icmp).map(\.stat.loss).min() else { return false }
        return far < min(0.05, gatewayLoss / 2)
    }
    /// It answers no ping, so what is lost before it looks the same as what is lost past it.
    var gatewayUnseen: Bool { gateway.isEmpty || gatewayLoss >= 1 }
    /// Whose loss rule 5 tells (spec rules/verdict.md). A ping is one packet; an HTTPS check fails when any of several is late.
    var teller: Measured {
        let icmp = internet.filter(\.role.isICMP), https = internet.filter { !$0.role.isICMP }
        return Self.worst(https.isEmpty || icmp.contains { $0.stat.loss < 0.5 } ? icmp : https)
    }
    /// spec rules/verdict.md, "Loss past the Gateway".
    func past(_ m: Measured) -> Double {
        guard lanUnstable, gatewayLoss < 1 else { return m.stat.loss }
        return max(0, 1 - (1 - m.stat.loss) / (1 - gatewayLoss))
    }
    /// The local network loses most of what the Internet members do.
    var lanExplainsCrit: Bool {
        gatewayLoss >= 0.2 && gatewayLoss < 1 && !internet.isEmpty
            && internet.allSatisfy { $0.stat.loss >= 0.05 } && worst.stat.loss >= 0.2 && past(best) <= gatewayLoss
    }
    /// For a step's detail: what of a member's loss is past the Gateway, while that differs.
    func pastText(_ m: Measured) -> String {
        lanUnstable && gatewayLoss < 1 ? "\(m.lost), \(Verdict.pct(past(m))) past the Gateway" : m.lost
    }
    var gatewayName: String { gateway.first?.url ?? "gateway" }
    func bestLoss(_ ms: [Measured]) -> Double { ms.map(\.stat.loss).min() ?? 1 }
    // Among equals the first in role order.
    var best: Measured { internet.first { m in internet.allSatisfy { m.shown <= $0.shown } }! }
    var worst: Measured { Self.worst(internet) }
    private static func worst(_ ms: [Measured]) -> Measured { ms.first { m in ms.allSatisfy { m.shown >= $0.shown } }! }
}

private struct RuleResult {
    var outcome: RuleStep.Outcome
    var detail: String
    var finding: Finding?

    static func passed(_ detail: String) -> Self { .init(outcome: .passed, detail: detail) }
    static func skipped(_ detail: String) -> Self { .init(outcome: .skipped, detail: detail) }
    static func fired(_ detail: String, _ rule: Rule, _ domain: FaultDomain, _ severity: Severity, _ headline: String) -> Self {
        .init(outcome: .fired, detail: detail,
              finding: Finding(rule: rule, domain: domain, severity: severity, headline: headline))
    }
}

private struct FlowRule: Sendable {
    enum Part: Sendable { case lan, internet, dns, local }
    var part: Part
    var id: RuleStep.ID
    var exit: RuleStep.Exit
    var check: String
    var reads: @Sendable (Role) -> Bool
    var judge: @Sendable (inout Facts) -> RuleResult

    init(_ part: Part, _ id: RuleStep.ID, _ check: String, exit: RuleStep.Exit = .next, reads: @escaping @Sendable (Role) -> Bool,
         _ judge: @escaping @Sendable (inout Facts) -> RuleResult) {
        self.part = part; self.id = id; self.check = check; self.exit = exit; self.reads = reads; self.judge = judge
    }
}

extension Verdict {
    /// Runs the flow once. With `judged` false the network's rules are left unreached.
    static func run(_ input: VerdictInput, judged: Bool = true, members: [RuleStep.Read] = []) -> (findings: [Finding], steps: [RuleStep]) {
        var facts = Facts(input)
        var findings: [Finding] = [], steps: [RuleStep] = []
        var networkEnded = !judged, internetDecided = false
        for rule in flow {
            let reads = members.filter { rule.reads($0.role) }
            func add(_ outcome: RuleStep.Outcome, _ detail: String, _ finding: Finding? = nil) {
                steps.append(RuleStep(rule.id, rule.check, exit: rule.exit, outcome, detail, reads: reads, finding: finding))
            }
            if rule.part != .local, networkEnded {
                add(.unreached, "an earlier step ended the walk")
            } else if rule.part == .internet, internetDecided {
                add(.skipped, "an earlier step decided")
            } else if rule.part == .internet, facts.internet.isEmpty {
                add(.skipped, "no Internet member measured")
            } else {
                let result = rule.judge(&facts)
                add(result.outcome, result.detail, result.finding)
                guard let finding = result.finding else { continue }
                findings.append(finding)
                switch rule.exit {
                case .next: break
                case .dns: internetDecided = true
                case .verdict: networkEnded = true
                }
            }
        }
        return (findings, steps)
    }

    /// The walk an app shows: how the Verdict's state was reached, then each rule in order. A
    /// rule's step fires exactly where `evaluate` gives its Finding. Always the same steps, except
    /// none when Diagnostics is off. `members` are the Diagnostics members that are on, in role
    /// order, for the steps to name even before their first result; without them, the measured ones.
    public static func walk(_ input: VerdictInput, state: VerdictState = .judged, evidence: Bool = true,
                            members: [RuleStep.Read]? = nil) -> [RuleStep] {
        let members = members ?? input.diagnostics.map { RuleStep.Read(role: $0.role, probe: $0.url) }
        // Judged only ever follows evidence.
        let evidence = evidence || state == .judged
        /// The three steps before the rules; the first to fire leaves the rest unreached.
        func before(measuring: Bool, connected: Bool) -> [RuleStep] {
            var ended = false
            func step(_ id: RuleStep.ID, _ check: String, _ ok: Bool, _ passed: String, _ fired: String,
                      reads: [RuleStep.Read] = []) -> RuleStep {
                if ended { return RuleStep(id, check, exit: .verdict, .unreached, "an earlier step ended the walk", reads: reads) }
                ended = !ok
                return RuleStep(id, check, exit: .verdict, ok ? .passed : .fired, ok ? passed : fired, reads: reads, finding: ok ? nil : state.finding)
            }
            let offline = if case .offline(let headline) = state { headline } else { "" }
            return [
                step(.measuring, "Measurements running", measuring, "Probes are being sent", "not measuring: in a Pause, or one just ended"),
                step(.connection, "Network connection", connected, "the OS reports a usable path", offline),
                step(.evidence, "Results to judge", evidence, "a Gateway or Internet Probe has a result",
                     "no Gateway or Internet Probe has a result yet",
                     reads: members.filter { $0.role == .gateway || $0.role.isInternet }),
            ]
        }
        switch state {
        case .off: return []
        case .paused:
            let rules = run(input, judged: false, members: members).steps.map {
                RuleStep($0.id, $0.check, exit: $0.exit, .unreached, "an earlier step ended the walk", reads: $0.reads)
            }
            return before(measuring: false, connected: false) + rules
        case .offline: return before(measuring: true, connected: false) + run(input, judged: false, members: members).steps
        case .checking, .judged: return before(measuring: true, connected: true) + run(input, judged: evidence, members: members).steps
        }
    }

    private static let flow: [FlowRule] = [
        // 1
        FlowRule(.lan, .gateway, "Gateway reachable", exit: .verdict, reads: { $0 == .gateway }) { f in
            guard !f.gateway.isEmpty else { return .skipped("no Gateway measured") }
            let best = f.bestLoss(f.internet)
            let detail = "\(f.gatewayName) \(pct(f.gatewayLoss)) lost, best Internet \(pct(best)); both at 50% or more is a LAN fault"
            guard f.gatewayLoss >= 0.5, best >= 0.5 else { return .passed(detail) }
            return .fired(detail, .gatewayUnreachable, .lan, .crit, "Your router isn't answering")
        },
        // 2
        FlowRule(.lan, .lan, "Local network steady", reads: { $0 == .gateway }) { f in
            guard !f.gateway.isEmpty else { return .skipped("no Gateway measured") }
            let detail = "\(f.gatewayName) \(pct(f.gatewayLoss)) lost; 5% or more is unstable"
            guard f.gatewayLoss >= 0.05 else { return .passed(detail) }
            guard f.lanUnstable else { return .passed("\(f.gatewayName) \(pct(f.gatewayLoss)) lost, but pings through it arrive: it ignores its own") }
            return .fired(detail, .lanUnstable, .lan, f.lanExplainsCrit ? .crit : .warn, "Losing \(pct(f.gatewayLoss)) of packets on the way to your router")
        },
        // A sign-in page explains Internet loss and hijacks DNS.
        FlowRule(.lan, .signIn, "No sign-in page", exit: .verdict, reads: { $0 == .captivePortal }) { f in
            let answer = f.input.last(.captivePortal)
            guard f.input.captivePortal || answer != nil else { return .skipped("not measured") }
            let detail = f.input.captivePortal
                ? "the OS reports a captive network"
                : "plain HTTP answered \(answer?.httpStatus ?? 204) with \(answer?.bodyBytes ?? 0) bytes; 204 and 0 means none"
            guard f.input.portalSignal else { return .passed(detail) }
            return .fired(detail, .captivePortal, .captivePortal, .warn, "This network wants you to sign in")
        },
        // One address family down while the other works: say so, then judge only the working one,
        // so a broken IPv6 path never reads as a remote host's problem.
        FlowRule(.lan, .families, "IPv4 and IPv6 both work", reads: \.isInternet) { f in
            let v4 = f.internet.filter { $0.role.family == .ip4 }
            let v6 = f.internet.filter { $0.role.family == .ip6 }
            guard !v4.isEmpty, !v6.isEmpty else { return .skipped("only one family measured") }
            func works(_ ms: [Measured]) -> Bool { ms.contains { $0.stat.loss < 0.05 } }
            let detail = "best IPv4 \(pct(f.bestLoss(v4))), best IPv6 \(pct(f.bestLoss(v6))); "
                + "a family is broken at 50% while the other works"
            if f.bestLoss(v6) >= 0.5, works(v4) {
                f.internet = v4
                return .fired(detail, .ipv6Broken, f.blame, .warn, f.vpn
                    ? "Your VPN doesn't carry IPv6; IPv4 works"
                    : "IPv6 is broken here; IPv4 works")
            }
            if f.bestLoss(v4) >= 0.5, works(v6) {
                f.internet = v6
                return .fired(detail, .ipv4Broken, f.blame, .crit, f.vpn
                    ? "Your VPN doesn't carry IPv4; IPv6 works"
                    : "IPv4 is broken here; IPv6 works")
            }
            return .passed(detail)
        },
        // 3
        FlowRule(.internet, .internet, "Internet reachable", exit: .dns, reads: \.isInternet) { f in
            let detail = "best Internet \(f.pastText(f.best)); 50% or more is unreachable"
            guard f.past(f.best) >= 0.5 else { return .passed(detail) }
            return .fired(detail, .internetUnreachable, f.blame, .crit, f.vpn
                ? "No internet through your VPN"
                : "No internet from your provider")
        },
        // 4
        FlowRule(.internet, .ping, "Ping not filtered", exit: .dns, reads: \.isInternet) { f in
            let icmp = f.internet.filter(\.role.isICMP), https = f.internet.filter { !$0.role.isICMP }
            guard !icmp.isEmpty, !https.isEmpty else { return .skipped("only one of ICMP and HTTPS measured") }
            func names(_ ms: [Measured]) -> String { ms.map(\.lost).joined(separator: ", ") }
            let detail = "ICMP: \(names(icmp)); HTTPS: \(names(https))"
            guard icmp.allSatisfy({ $0.stat.loss >= 0.5 }), https.contains(where: { $0.stat.loss < 0.05 })
            else { return .passed(detail) }
            return .fired(detail, .icmpFiltered, f.vpn ? .vpn : .icmpFiltering, .warn, f.vpn
                ? "Your VPN blocks ping; the web works"
                : "This network blocks ping; the web works")
        },
        // 5
        FlowRule(.internet, .isp, "ISP not losing packets", exit: .dns, reads: \.isInternet) { f in
            guard f.worst.stat.loss >= 0.05 else { return .passed("every Internet member under 5% lost") }
            let teller = f.teller, loss = pct(teller.stat.loss), unseen = f.gatewayUnseen && !f.vpn
            let detail = "worst \(f.pastText(teller)); every Internet member at 5% or more "
                + (unseen ? "is loss on the way, and the Gateway answers no ping to tell where" : "blames the ISP")
            guard f.internet.allSatisfy({ f.past($0) >= 0.05 }) else { return .passed(detail) }
            return .fired(detail, .ispLoss, unseen ? .internet : f.blame, f.past(teller) >= 0.2 ? .crit : .warn, unseen
                ? "Losing \(loss) of packets on the way to the internet"
                : "Your \(f.vpn ? "VPN" : "provider") is losing \(loss) of packets")
        },
        // 6: compares hosts, not members. ICMP lost to a host whose HTTPS is fine is not that
        // host's problem.
        FlowRule(.internet, .hosts, "Every host answers", exit: .dns, reads: \.isInternet) { f in
            let worst = f.worst
            guard worst.stat.loss >= 0.05 else { return .passed("every Internet member under 5% lost") }
            guard f.past(worst) >= 0.05 else { return .passed("worst \(worst.lost), no more than the Gateway loses") }
            guard let good = f.internet.first(where: { $0.stat.loss < 0.05 && $0.host != worst.host })
            else { return .passed("worst \(worst.lost), but no member on another host is fine") }
            return .fired("worst \(worst.lost); \(good.lost) on another host is fine", .remoteLoss, .remote, .warn,
                          "\(worst.host) is losing \(pct(worst.stat.loss)); \(good.host) is fine")
        },
        // 7
        FlowRule(.internet, .upload, "Upload not saturated", reads: { $0 == .net }) { f in
            guard let up = f.input.last(.net)?.up else { return .skipped("upload not measured") }
            guard up > 1_000_000, up >= 0.8 * f.input.uploadPeakBps,
                  let p = f.internet.first(where: { p in
                      guard let rtt = p.stat.rttMs, let base = p.stat.baselineMs else { return false }
                      return rtt > 3 * base && rtt - base > 30
                  })
            else { return .passed("no RTT above 3× its baseline while upload is near its peak") }
            let headline = "Upload saturated (\(bytes(up))/s): \(ms(p.stat.rttMs!)) ms vs \(ms(p.stat.baselineMs!)) ms normal"
            return .fired(headline, .uploadSaturated, .selfSaturation, .warn, headline)
        },
        FlowRule(.dns, .dns, "DNS answers", reads: { $0 == .systemDNS || $0 == .directDNS }) { f in
            func bad(_ m: Measured) -> Bool { m.stat.loss >= 0.3 || (m.stat.rttMs ?? 0) > 250 }
            guard let system = f.member(.systemDNS) else { return .skipped("system DNS not measured") }
            let rtt = system.stat.rttMs.map { "\(ms($0)) ms" } ?? "no reply"
            var detail = "\(system.url) \(pct(system.stat.loss)) lost, \(rtt); bad at 30% lost or over 250 ms"
            guard bad(system) else { return .passed(detail) }
            let headline = system.stat.loss >= 0.3
                ? "Your DNS server is losing \(pct(system.stat.loss))"
                : "Your DNS server is slow (\(ms(system.stat.rttMs!)) ms)"
            if let direct = f.member(.directDNS), !bad(direct) { detail += "; \(direct.url) answers fine" }
            return .fired(detail, .dns, .dns, .warn, headline)
        },
        // spec rules/verdict.md, "Local rules": each reads its member's last successful result.
        FlowRule(.local, .cpu, "CPU", reads: { $0 == .cpu }) { f in
            guard let cpu = f.input.last(.cpu)?.busy else { return .skipped("not measured") }
            let detail = "\(whole(cpu))% busy; 90% or more is pinned"
            guard cpu >= 90 else { return .passed(detail) }
            return .fired(detail, .cpuPinned, .localLoad, .crit, "CPU pinned at \(whole(cpu))%")
        },
        FlowRule(.local, .memory, "Memory", reads: { $0 == .memory }) { f in
            guard let m = f.input.last(.memory), m.pressure != nil || m.pageIns != nil else { return .skipped("not measured") }
            let detail = [m.pressure.map { "pressure \($0.rawValue.capitalized)" }, m.pageIns.map { "paging in \(bytes($0))/s" }]
                .compactMap { $0 }.joined(separator: ", ")
            if m.pressure == .critical { return .fired(detail, .memoryExhausted, .localLoad, .crit, "Memory nearly exhausted") }
            // 1000 pages/s of 4 KiB.
            if let rate = m.pageIns, rate >= 4_096_000 {
                return .fired(detail, .paging, .localLoad, .warn, "Paging heavily: \(bytes(rate))/s from disk")
            }
            return .passed(detail)
        },
        FlowRule(.local, .disk, "Disk", reads: { $0 == .disk }) { f in
            guard let disks = f.input.last(.disk)?.disks else { return .skipped("not measured") }
            // The busiest; on a tie, the first listed.
            func busiest(_ ds: [ProbeDetails.Disk]) -> ProbeDetails.Disk? {
                ds.reduce(nil) { top, d in top.map { $0.busy >= d.busy } == true ? top : d }
            }
            let detail = busiest(disks).map {
                "busiest \(whole($0.busy))% busy, \(whole($0.responseMs)) ms; saturated at 90% and 50 ms"
            } ?? "no disks"
            guard let d = busiest(disks.filter { $0.busy >= 90 && $0.responseMs >= 50 }) else { return .passed(detail) }
            return .fired(detail, .diskSaturated, .localLoad, .warn,
                          "Disk saturated: \(whole(d.busy))% busy, \(whole(d.responseMs)) ms response")
        },
    ]
}

extension Rule {
    /// The step that fires this rule, for a Finding that Settling still shows after its step passed.
    public var step: RuleStep.ID {
        switch self {
        case .resuming: .measuring
        case .offline: .connection
        case .checking: .evidence
        case .gatewayUnreachable: .gateway
        case .lanUnstable: .lan
        case .captivePortal: .signIn
        case .ipv6Broken, .ipv4Broken: .families
        case .internetUnreachable: .internet
        case .icmpFiltered: .ping
        case .ispLoss: .isp
        case .remoteLoss: .hosts
        case .uploadSaturated: .upload
        case .dns: .dns
        case .cpuPinned: .cpu
        case .memoryExhausted, .paging: .memory
        case .diskSaturated: .disk
        }
    }
}
