// rules/verdict.md, walked rule by rule for the Panel, as Windows' verdict crate does.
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

extension Verdict {
    /// Each rule in the order `evaluate` checks it. A step fires exactly where `evaluate` gives
    /// that rule's Finding.
    public static func walk(_ input: VerdictInput) -> [RuleStep] {
        var w = Walk()
        if !input.pathUp {
            w.step(.fired, "Network connection", "the OS reports no usable network path")
        } else if let via = input.viaMissing {
            w.step(.fired, "Network connection", "\(via) is absent")
        } else if resumingForWalk(input) {
            w.step(.fired, "Measuring", "a Pause just ended; no Probe has results yet")
        } else {
            w.step(.passed, "Network connection", "the OS reports a usable path")
            if network(input, &w) { dns(input, &w) }
        }
        local(input, &w)
        return w.steps.map { s in
            var s = s
            let roles = reads(s.check)
            s.reads = input.diagnostics.filter { roles.contains($0.role) }.map { RuleStep.Read(role: $0.role, probe: $0.url) }
            return s
        }
    }

    private struct Walk {
        var steps: [RuleStep] = []
        mutating func step(_ o: RuleStep.Outcome, _ check: String, _ detail: String) {
            steps.append(RuleStep(o, check, detail))
        }
        mutating func checked(_ fired: Bool, _ check: String, _ detail: String) {
            step(fired ? .fired : .passed, check, detail)
        }
    }

    private static func reads(_ check: String) -> [Role] {
        switch check {
        case "Gateway reachable", "Local network steady": [.gateway]
        case "No sign-in page": [.captivePortal]
        case "IPv4 and IPv6 both work", "Internet reachable", "Ping not filtered", "ISP not losing packets",
             "Every host answers": Role.allCases.filter(\.isInternet)
        case "Upload not saturated": [.net]
        case "DNS answers": [.systemDNS, .directDNS]
        case "CPU": [.cpu]
        case "Memory": [.memory]
        case "Disk": [.disk]
        default: []
        }
    }

    private struct M {
        var role: Role
        var host: String
        var url: String
        var stat: ProbeStats
    }

    private static func stats(_ input: VerdictInput, _ keep: (Role) -> Bool) -> [M] {
        input.diagnostics.compactMap { m in
            keep(m.role) ? m.stat.map { M(role: m.role, host: m.url.host, url: m.url.url, stat: $0) } : nil
        }
    }

    /// As `evaluate`'s Resuming: no Gateway or Internet member, within a window of a Pause.
    private static func resumingForWalk(_ input: VerdictInput) -> Bool {
        guard let since = input.sincePauseS, since < input.windowS else { return false }
        return stats(input) { $0 == .gateway || $0.isInternet }.isEmpty
    }

    /// The network rules; false where one stops the DNS rule too (a LAN down, a sign-in page).
    private static func network(_ input: VerdictInput, _ w: inout Walk) -> Bool {
        let counts = { (m: M) in m.stat.baselineMs != nil || m.stat.loss > 0 }
        let gateway = stats(input) { $0 == .gateway }.filter(counts)
        var internet = stats(input, \.isInternet).filter(counts)
        func best(_ ms: [M]) -> Double { ms.map(\.stat.loss).min() ?? 1 }
        func lost(_ m: M) -> String { "\(m.url) \(pct(m.stat.loss))" }
        let gatewayLoss = gateway.map(\.stat.loss).max() ?? 0
        let gatewayName = gateway.first?.url ?? "gateway"

        if gateway.isEmpty {
            w.step(.skipped, "Gateway reachable", "no Gateway measured")
            w.step(.skipped, "Local network steady", "no Gateway measured")
        } else {
            let down = gatewayLoss >= 0.5 && best(internet) >= 0.5
            w.checked(down, "Gateway reachable", "\(gatewayName) \(pct(gatewayLoss)) lost, best Internet "
                + "\(pct(best(internet))); both at 50% or more is a LAN fault")
            if down { return false }
            w.checked(gatewayLoss >= 0.05, "Local network steady", "\(gatewayName) \(pct(gatewayLoss)) lost; 5% or more is unstable")
        }

        let portal = input.last(.captivePortal)
        w.checked(input.portalSignal, "No sign-in page", input.captivePortal
            ? "the OS reports a captive network"
            : portal.map { "plain HTTP answered \($0.httpStatus ?? 204) with \($0.bodyBytes ?? 0) bytes; 204 and 0 means none" }
                ?? "not measured")
        if input.portalSignal { return false }

        let v4 = internet.filter { $0.role.family == .ip4 }
        let v6 = internet.filter { $0.role.family == .ip6 }
        func works(_ ms: [M]) -> Bool { ms.contains { $0.stat.loss < 0.05 } }
        if v4.isEmpty || v6.isEmpty {
            w.step(.skipped, "IPv4 and IPv6 both work", "only one family measured")
        } else {
            let v6Broken = best(v6) >= 0.5 && works(v4)
            let v4Broken = !v6Broken && best(v4) >= 0.5 && works(v6)
            w.checked(v6Broken || v4Broken, "IPv4 and IPv6 both work",
                      "best IPv4 \(pct(best(v4))), best IPv6 \(pct(best(v6))); a family is broken at 50% while the other works")
            if v6Broken { internet = v4 } else if v4Broken { internet = v6 }
        }

        let rules = ["Internet reachable", "Ping not filtered", "ISP not losing packets", "Every host answers", "Upload not saturated"]
        func decided(after n: Int) {
            for r in rules[(n + 1)...] { w.step(.skipped, r, "an earlier rule decided") }
        }
        guard !internet.isEmpty else {
            for r in rules { w.step(.skipped, r, "no Internet member measured") }
            return true
        }
        // As `evaluate`: loss compared as shown, a whole percent, the first in role order on a tie.
        func shown(_ m: M) -> Int { Int((m.stat.loss * 100).rounded()) }
        let bestM = internet.first { m in internet.allSatisfy { shown(m) <= shown($0) } }!
        let worst = internet.first { m in internet.allSatisfy { shown(m) >= shown($0) } }!
        let icmp = internet.filter(\.role.isICMP)
        let https = internet.filter { !$0.role.isICMP }
        func names(_ ms: [M]) -> String { ms.isEmpty ? "none" : ms.map(lost).joined(separator: ", ") }

        w.checked(bestM.stat.loss >= 0.5, rules[0], "best Internet \(lost(bestM)); 50% or more is unreachable")
        if bestM.stat.loss >= 0.5 { decided(after: 0); return true }

        let filtered = !icmp.isEmpty && icmp.allSatisfy { $0.stat.loss >= 0.5 } && https.contains { $0.stat.loss < 0.05 }
        w.checked(filtered, rules[1], "ICMP: \(names(icmp)); HTTPS: \(names(https))")
        if filtered { decided(after: 1); return true }

        if worst.stat.loss >= 0.05 {
            let says = "worst \(lost(worst))"
            let all = internet.allSatisfy { $0.stat.loss >= 0.05 }
            w.checked(all, rules[2], "\(says); every Internet member at 5% or more blames the ISP")
            if all { decided(after: 2); return true }
            if let good = internet.first(where: { $0.stat.loss < 0.05 && $0.host != worst.host }) {
                w.step(.fired, rules[3], "\(says); \(lost(good)) on another host is fine")
            } else {
                w.step(.passed, rules[3], "\(says), but no member on another host is fine")
            }
            decided(after: 3)
            return true
        }
        w.step(.passed, rules[2], "every Internet member under 5% lost")
        w.step(.passed, rules[3], "every Internet member under 5% lost")
        let saturated = evaluate(input).first { $0.rule == .uploadSaturated }
        w.checked(saturated != nil, rules[4], saturated?.headline ?? "no RTT above 3× its baseline while upload is near its peak")
        return true
    }

    private static func dns(_ input: VerdictInput, _ w: inout Walk) {
        guard let s = stats(input, { $0 == .systemDNS }).first else {
            w.step(.skipped, "DNS answers", "system DNS not measured")
            return
        }
        let bad = s.stat.loss >= 0.3 || (s.stat.rttMs ?? 0) > 250
        let rtt = s.stat.rttMs.map { "\(ms($0)) ms" } ?? "no reply"
        w.checked(bad, "DNS answers", "\(s.url) \(pct(s.stat.loss)) lost, \(rtt); bad at 30% lost or over 250 ms")
    }

    private static func local(_ input: VerdictInput, _ w: inout Walk) {
        if let cpu = input.last(.cpu)?.busy {
            w.checked(cpu >= 90, "CPU", "\(whole(cpu))% busy; 90% or more is pinned")
        } else {
            w.step(.skipped, "CPU", "not measured")
        }
        if let m = input.last(.memory), m.pressure != nil || m.pageIns != nil {
            let pressure = m.pressure.map { "pressure \($0.rawValue.capitalized)" }
            let paging = m.pageIns.map { "paging in \(bytes($0))/s" }
            w.checked(m.pressure == .critical || (m.pageIns ?? 0) >= 4_096_000, "Memory",
                      [pressure, paging].compactMap { $0 }.joined(separator: ", "))
        } else {
            w.step(.skipped, "Memory", "not measured")
        }
        if let disks = input.last(.disk)?.disks {
            var busiest: ProbeDetails.Disk?
            for d in disks where d.busy > (busiest?.busy ?? -1) { busiest = d }
            w.checked(disks.contains { $0.busy >= 90 && $0.responseMs >= 50 }, "Disk", busiest.map {
                "busiest \(whole($0.busy))% busy, \(whole($0.responseMs)) ms; saturated at 90% and 50 ms"
            } ?? "no disks")
        } else {
            w.step(.skipped, "Disk", "not measured")
        }
    }
}
