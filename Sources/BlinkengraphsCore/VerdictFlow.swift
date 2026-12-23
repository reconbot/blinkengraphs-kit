// rules/verdict.md as one flow: a list of rules, walked in order. Each gives its outcome, the
// Finding when it fires, and where the walk goes next. The Verdict and the Panel's rule walk are
// two readings of the same run, so they can't disagree.
import Foundation

/// One rule as the Verdict checked it, with the numbers it compared.
public struct RuleStep: Equatable, Sendable {
    public enum Outcome: Sendable {
        /// Checked, and nothing wrong.
        case passed
        /// Not checked: an earlier rule decided, or what it needs wasn't measured.
        case skipped
        /// Checked, and it gave a Finding.
        case fired
    }

    /// A Diagnostics member the rule reads, for the Panel to draw under it.
    public struct Read: Equatable, Sendable {
        public var role: Role
        public var probe: Probe
        public init(role: Role, probe: Probe) { self.role = role; self.probe = probe }
    }

    public var outcome: Outcome
    public var check: String
    public var detail: String
    /// In role order.
    public var reads: [Read]

    public init(_ outcome: Outcome, _ check: String, _ detail: String, reads: [Read] = []) {
        self.outcome = outcome; self.check = check; self.detail = detail; self.reads = reads
    }
}

/// A network member with its stats.
private struct Measured {
    var role: Role
    var host: String
    /// The member's URL as written, which headlines name (spec ADR 0006).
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
    var gatewayName: String { gateway.first?.url ?? "gateway" }
    func bestLoss(_ ms: [Measured]) -> Double { ms.map(\.stat.loss).min() ?? 1 }
    // Among equals the first in role order.
    var best: Measured { internet.first { m in internet.allSatisfy { m.shown <= $0.shown } }! }
    var worst: Measured { internet.first { m in internet.allSatisfy { m.shown >= $0.shown } }! }
}

/// Where the walk goes after a rule.
private enum Next {
    case nextRule
    /// Rules 3–7 are exclusive: the rest of them are skipped.
    case skipInternet
    /// Nothing more about the network or DNS can be judged.
    case endNetwork
}

private struct RuleResult {
    var outcome: RuleStep.Outcome
    var detail: String
    var finding: Finding?
    var next = Next.nextRule

    static func passed(_ detail: String, _ next: Next = .nextRule) -> Self { .init(outcome: .passed, detail: detail, next: next) }
    static func skipped(_ detail: String) -> Self { .init(outcome: .skipped, detail: detail) }
    static func fired(_ detail: String, _ rule: Rule, _ domain: FaultDomain, _ severity: Severity, _ headline: String,
                      _ next: Next = .nextRule) -> Self {
        .init(outcome: .fired, detail: detail,
              finding: Finding(rule: rule, domain: domain, severity: severity, headline: headline), next: next)
    }
}

private struct FlowRule: Sendable {
    enum Part: Sendable { case lan, internet, dns, local }
    var part: Part
    var check: String
    var reads: @Sendable (Role) -> Bool
    var judge: @Sendable (inout Facts) -> RuleResult

    init(_ part: Part, _ check: String, reads: @escaping @Sendable (Role) -> Bool,
         _ judge: @escaping @Sendable (inout Facts) -> RuleResult) {
        self.part = part; self.check = check; self.reads = reads; self.judge = judge
    }
}

extension Verdict {
    /// Runs the flow once. Rules after the one that ended the network's part aren't walked.
    static func run(_ input: VerdictInput) -> (findings: [Finding], steps: [RuleStep]) {
        var facts = Facts(input)
        var findings: [Finding] = [], steps: [RuleStep] = []
        var networkEnded = false, internetDecided = false
        for rule in flow where rule.part == .local || !networkEnded {
            let result: RuleResult
            if rule.part == .internet, internetDecided {
                result = .skipped("an earlier rule decided")
            } else if rule.part == .internet, facts.internet.isEmpty {
                result = .skipped("no Internet member measured")
            } else {
                result = rule.judge(&facts)
            }
            switch result.next {
            case .nextRule: break
            case .skipInternet: internetDecided = true
            case .endNetwork: networkEnded = true
            }
            if let f = result.finding { findings.append(f) }
            let reads = input.diagnostics.filter { rule.reads($0.role) }.map { RuleStep.Read(role: $0.role, probe: $0.url) }
            steps.append(RuleStep(result.outcome, rule.check, result.detail, reads: reads))
        }
        return (findings, steps)
    }

    /// The walk the Panel shows: how the Verdict's state was reached, then each rule in order.
    /// A rule's step fires exactly where `evaluate` gives its Finding.
    public static func walk(_ input: VerdictInput, state: VerdictState = .judged, evidence: Bool = true) -> [RuleStep] {
        let connected = RuleStep(.passed, "Network connection", "the OS reports a usable path")
        let rules = run(input).steps
        let local = rules.suffix(flow.filter { $0.part == .local }.count)
        switch state {
        case .off: return []
        case .paused: return [RuleStep(.fired, "Measuring", "not measuring: in a Pause, or one just ended")]
        case .offline(let headline): return [RuleStep(.fired, "Network connection", headline)] + local
        case .checking where !evidence:
            return [connected, RuleStep(.fired, "Measuring", "no Gateway or Internet Probe has a result yet")] + local
        case .checking, .judged: return [connected] + rules
        }
    }

    private static let flow: [FlowRule] = [
        // 1
        FlowRule(.lan, "Gateway reachable", reads: { $0 == .gateway }) { f in
            guard !f.gateway.isEmpty else { return .skipped("no Gateway measured") }
            let best = f.bestLoss(f.internet)
            let detail = "\(f.gatewayName) \(pct(f.gatewayLoss)) lost, best Internet \(pct(best)); both at 50% or more is a LAN fault"
            guard f.gatewayLoss >= 0.5, best >= 0.5 else { return .passed(detail) }
            return .fired(detail, .gatewayUnreachable, .lan, .crit, "Gateway unreachable: Wi-Fi or LAN problem", .endNetwork)
        },
        // 2
        FlowRule(.lan, "Local network steady", reads: { $0 == .gateway }) { f in
            guard !f.gateway.isEmpty else { return .skipped("no Gateway measured") }
            let detail = "\(f.gatewayName) \(pct(f.gatewayLoss)) lost; 5% or more is unstable"
            guard f.gatewayLoss >= 0.05 else { return .passed(detail) }
            return .fired(detail, .lanUnstable, .lan, .warn, "Local network unstable: gateway losing \(pct(f.gatewayLoss))")
        },
        // A sign-in page explains Internet loss and hijacks DNS.
        FlowRule(.lan, "No sign-in page", reads: { $0 == .captivePortal }) { f in
            let detail = f.input.captivePortal
                ? "the OS reports a captive network"
                : f.input.last(.captivePortal).map {
                    "plain HTTP answered \($0.httpStatus ?? 204) with \($0.bodyBytes ?? 0) bytes; 204 and 0 means none"
                } ?? "not measured"
            guard f.input.portalSignal else { return .passed(detail) }
            return .fired(detail, .captivePortal, .captivePortal, .warn, "Sign-in page is blocking the internet", .endNetwork)
        },
        // One address family down while the other works: say so, then judge only the working one,
        // so a broken IPv6 path never reads as a remote host's problem.
        FlowRule(.lan, "IPv4 and IPv6 both work", reads: \.isInternet) { f in
            let v4 = f.internet.filter { $0.role.family == .ip4 }
            let v6 = f.internet.filter { $0.role.family == .ip6 }
            guard !v4.isEmpty, !v6.isEmpty else { return .skipped("only one family measured") }
            func works(_ ms: [Measured]) -> Bool { ms.contains { $0.stat.loss < 0.05 } }
            let detail = "best IPv4 \(pct(f.bestLoss(v4))), best IPv6 \(pct(f.bestLoss(v6))); "
                + "a family is broken at 50% while the other works"
            if f.bestLoss(v6) >= 0.5, works(v4) {
                f.internet = v4
                return .fired(detail, .ipv6Broken, f.blame, .warn, f.vpn
                    ? "IPv6 broken; IPv4 works: VPN has no IPv6 route"
                    : "IPv6 broken; IPv4 works: ISP or router IPv6 problem")
            }
            if f.bestLoss(v4) >= 0.5, works(v6) {
                f.internet = v6
                return .fired(detail, .ipv4Broken, f.blame, .crit, f.vpn
                    ? "IPv4 broken; IPv6 works: VPN has no IPv4 route"
                    : "IPv4 broken; IPv6 works: ISP or router IPv4 problem")
            }
            return .passed(detail)
        },
        // 3
        FlowRule(.internet, "Internet reachable", reads: \.isInternet) { f in
            let detail = "best Internet \(f.best.lost); 50% or more is unreachable"
            guard f.best.stat.loss >= 0.5 else { return .passed(detail) }
            return .fired(detail, .internetUnreachable, f.blame, .crit, f.vpn
                ? "Internet unreachable through VPN: VPN or its exit problem"
                : f.gateway.isEmpty
                    ? "Internet unreachable, gateway not measured: ISP or WAN problem"
                    : "Gateway OK, internet unreachable: ISP or WAN problem", .skipInternet)
        },
        // 4
        FlowRule(.internet, "Ping not filtered", reads: \.isInternet) { f in
            let icmp = f.internet.filter(\.role.isICMP), https = f.internet.filter { !$0.role.isICMP }
            func names(_ ms: [Measured]) -> String { ms.isEmpty ? "none" : ms.map(\.lost).joined(separator: ", ") }
            let detail = "ICMP: \(names(icmp)); HTTPS: \(names(https))"
            guard !icmp.isEmpty, icmp.allSatisfy({ $0.stat.loss >= 0.5 }), https.contains(where: { $0.stat.loss < 0.05 })
            else { return .passed(detail) }
            return .fired(detail, .icmpFiltered, f.vpn ? .vpn : .icmpFiltering, .warn, f.vpn
                ? "ICMP blocked; TCP gets through: VPN filters ping"
                : "ICMP blocked; TCP gets through: something filters ping", .skipInternet)
        },
        // 5
        FlowRule(.internet, "ISP not losing packets", reads: \.isInternet) { f in
            let worst = f.worst, loss = pct(worst.stat.loss)
            guard worst.stat.loss >= 0.05 else { return .passed("every Internet member under 5% lost") }
            let detail = "worst \(worst.lost); every Internet member at 5% or more blames the ISP"
            guard f.internet.allSatisfy({ $0.stat.loss >= 0.05 }) else { return .passed(detail) }
            return .fired(detail, .ispLoss, f.blame, worst.stat.loss >= 0.2 ? .crit : .warn, f.vpn
                ? "\(worst.url) losing \(loss) through VPN: VPN or its exit problem"
                : "\(f.gateway.isEmpty ? "" : "Gateway OK, ")\(worst.url) losing \(loss): ISP problem", .skipInternet)
        },
        // 6: compares hosts, not members. ICMP lost to a host whose HTTPS is fine is not that
        // host's problem.
        FlowRule(.internet, "Every host answers", reads: \.isInternet) { f in
            let worst = f.worst
            guard worst.stat.loss >= 0.05 else { return .passed("every Internet member under 5% lost") }
            guard let good = f.internet.first(where: { $0.stat.loss < 0.05 && $0.host != worst.host })
            else { return .passed("worst \(worst.lost), but no member on another host is fine") }
            return .fired("worst \(worst.lost); \(good.lost) on another host is fine", .remoteLoss, .remote, .warn,
                          "\(worst.url) losing \(pct(worst.stat.loss)), \(good.url) fine: problem is on their side", .skipInternet)
        },
        // 7
        FlowRule(.internet, "Upload not saturated", reads: { $0 == .net }) { f in
            guard let up = f.input.last(.net)?.up, up > 1_000_000, up >= 0.8 * f.input.uploadPeakBps,
                  let p = f.internet.first(where: { p in
                      guard let rtt = p.stat.rttMs, let base = p.stat.baselineMs else { return false }
                      return rtt > 3 * base && rtt - base > 30
                  })
            else { return .passed("no RTT above 3× its baseline while upload is near its peak") }
            let headline = "Upload saturated (\(bytes(up))/s): \(ms(p.stat.rttMs!)) ms vs \(ms(p.stat.baselineMs!)) ms normal"
            return .fired(headline, .uploadSaturated, .selfSaturation, .warn, headline)
        },
        FlowRule(.dns, "DNS answers", reads: { $0 == .systemDNS || $0 == .directDNS }) { f in
            func bad(_ m: Measured) -> Bool { m.stat.loss >= 0.3 || (m.stat.rttMs ?? 0) > 250 }
            guard let system = f.member(.systemDNS) else { return .skipped("system DNS not measured") }
            let rtt = system.stat.rttMs.map { "\(ms($0)) ms" } ?? "no reply"
            let detail = "\(system.url) \(pct(system.stat.loss)) lost, \(rtt); bad at 30% lost or over 250 ms"
            guard bad(system) else { return .passed(detail) }
            var headline = system.stat.loss >= 0.3
                ? "Your DNS server is losing \(pct(system.stat.loss))"
                : "Your DNS server is slow (\(ms(system.stat.rttMs!)) ms)"
            if let direct = f.member(.directDNS), !bad(direct) { headline += "; \(direct.url) answers fine" }
            return .fired(detail, .dns, .dns, .warn, headline)
        },
        // spec rules/verdict.md, "Local rules": each reads its member's last successful result.
        FlowRule(.local, "CPU", reads: { $0 == .cpu }) { f in
            guard let cpu = f.input.last(.cpu)?.busy else { return .skipped("not measured") }
            let detail = "\(whole(cpu))% busy; 90% or more is pinned"
            guard cpu >= 90 else { return .passed(detail) }
            return .fired(detail, .cpuPinned, .localLoad, .crit, "CPU pinned at \(whole(cpu))%")
        },
        FlowRule(.local, "Memory", reads: { $0 == .memory }) { f in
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
        FlowRule(.local, "Disk", reads: { $0 == .disk }) { f in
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
