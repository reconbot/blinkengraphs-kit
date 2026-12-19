// rules/verdict.md
import Foundation

public enum FaultDomain: String, Codable, Sendable {
    case localLoad = "LocalLoad", lan = "Lan", isp = "Isp", dns = "Dns", remote = "Remote"
    case icmpFiltering = "IcmpFiltering", selfSaturation = "SelfSaturation", offline = "Offline", vpn = "Vpn"
    case captivePortal = "CaptivePortal", clear = "Clear", paused = "Paused"
}

/// Declared most severe first; `Comparable` sorts in that order.
public enum Severity: String, Codable, Comparable, Sendable {
    case crit = "Crit", warn = "Warn", ok = "Ok"

    private var rank: Int { switch self { case .crit: 0; case .warn: 1; case .ok: 2 } }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

/// The rule a Finding came from, by its Settling id (spec rules/verdict.md, "Settling").
/// Declared in the id table's order, which Settling and Episode ties follow.
public enum Rule: String, Codable, CaseIterable, Comparable, Sendable {
    case offline, resuming
    case gatewayUnreachable = "gateway-unreachable", lanUnstable = "lan-unstable"
    case captivePortal = "captive-portal", ipv6Broken = "ipv6-broken", ipv4Broken = "ipv4-broken"
    case internetUnreachable = "internet-unreachable", icmpFiltered = "icmp-filtered"
    case ispLoss = "isp-loss", remoteLoss = "remote-loss", uploadSaturated = "upload-saturated"
    case dns
    case cpuPinned = "cpu-pinned", memoryExhausted = "memory-exhausted", paging
    case diskSaturated = "disk-saturated"

    private var rank: Int { Self.allCases.firstIndex(of: self)! }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

public struct Finding: Codable, Equatable, Sendable {
    /// Nil only for All clear.
    public var rule: Rule?
    public var domain: FaultDomain
    public var severity: Severity
    public var headline: String

    public init(rule: Rule? = nil, domain: FaultDomain, severity: Severity, headline: String) {
        self.rule = rule; self.domain = domain; self.severity = severity; self.headline = headline
    }

    public static let allClear = Finding(domain: .clear, severity: .ok, headline: "All clear")
}

/// The details of a Probe's last successful result that the Verdict reads (spec rules/probe.md,
/// "Schemes"): a local Probe's Metrics, or the Captive-portal member's response.
public struct ProbeDetails: Codable, Equatable, Sendable {
    public enum Pressure: String, Codable, Sendable { case normal, warn, critical }

    public struct Disk: Codable, Equatable, Sendable {
        /// Share of time with at least one request in flight, in %.
        public var busy: Double
        /// Mean time per completed request, in ms.
        public var responseMs: Double
        public init(busy: Double, responseMs: Double) { self.busy = busy; self.responseMs = responseMs }
        enum CodingKeys: String, CodingKey { case busy, responseMs = "response_ms" }
    }

    /// `cpu`: the non-idle share of all logical CPUs, in %.
    public var busy: Double?
    /// `memory`: the Memory Pressure level.
    public var pressure: Pressure?
    /// `memory`: bytes read from disk into memory per second.
    public var pageIns: Double?
    /// `disk`: one per physical disk.
    public var disks: [Disk]?
    /// `net`: bytes per second.
    public var down: Double?
    public var up: Double?
    /// `http`: the response's status and the length of its body.
    public var httpStatus: Int?
    public var bodyBytes: Int?

    public init(busy: Double? = nil, pressure: Pressure? = nil, pageIns: Double? = nil, disks: [Disk]? = nil,
                down: Double? = nil, up: Double? = nil, httpStatus: Int? = nil, bodyBytes: Int? = nil) {
        self.busy = busy; self.pressure = pressure; self.pageIns = pageIns; self.disks = disks
        self.down = down; self.up = up; self.httpStatus = httpStatus; self.bodyBytes = bodyBytes
    }

    enum CodingKeys: String, CodingKey {
        case busy, pressure, pageIns = "page_ins", disks, down, up
        case httpStatus = "http_status", bodyBytes = "body_bytes"
    }
}

public struct VerdictInput: Codable, Sendable {
    /// One Diagnostics member. A network member carries `stat`; a local member and the
    /// Captive-portal member carry `last`. One that is off, has no stats, or has never
    /// succeeded is absent from the input.
    public struct Member: Codable, Sendable {
        public var role: Role
        public var url: Probe
        public var stat: ProbeStats?
        public var last: ProbeDetails?
        public init(role: Role, url: Probe, stat: ProbeStats? = nil, last: ProbeDetails? = nil) {
            self.role = role; self.url = url; self.stat = stat; self.last = last
        }
    }

    /// In role order, which ties follow.
    public var diagnostics: [Member]
    public var uploadPeakBps: Double
    /// Whether the OS reports any usable network path; absent in a vector means true.
    public var pathUp: Bool
    /// The adapter Diagnostics' `via` names, when that adapter is absent.
    public var viaMissing: String?
    /// Whether the traffic goes through a VPN tunnel; absent in a vector means false.
    public var viaVPN: Bool
    /// Whether the OS reports a captive network; absent in a vector means false.
    public var captivePortal: Bool
    /// Seconds since the last Pause ended; nil when there has been none.
    public var sincePauseS: Double?
    /// `history.recent_window_s`: how long after a Pause "Resuming measurements" can show.
    public var windowS: Double

    public init(diagnostics: [Member], uploadPeakBps: Double = 0, pathUp: Bool = true, viaMissing: String? = nil,
                viaVPN: Bool = false, captivePortal: Bool = false, sincePauseS: Double? = nil, windowS: Double = 30) {
        self.diagnostics = diagnostics; self.uploadPeakBps = uploadPeakBps
        self.pathUp = pathUp; self.viaMissing = viaMissing; self.viaVPN = viaVPN; self.captivePortal = captivePortal
        self.sincePauseS = sincePauseS; self.windowS = windowS
    }

    enum CodingKeys: String, CodingKey {
        case diagnostics, uploadPeakBps = "upload_peak_bps", pathUp = "path_up", viaMissing = "via_missing"
        case viaVPN = "via_vpn", captivePortal = "captive_portal", sincePauseS = "since_pause_s"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        diagnostics = try c.decode([Member].self, forKey: .diagnostics)
        uploadPeakBps = try c.decodeIfPresent(Double.self, forKey: .uploadPeakBps) ?? 0
        pathUp = try c.decodeIfPresent(Bool.self, forKey: .pathUp) ?? true
        viaMissing = try c.decodeIfPresent(String.self, forKey: .viaMissing)
        viaVPN = try c.decodeIfPresent(Bool.self, forKey: .viaVPN) ?? false
        captivePortal = try c.decodeIfPresent(Bool.self, forKey: .captivePortal) ?? false
        sincePauseS = try c.decodeIfPresent(Double.self, forKey: .sincePauseS)
        windowS = 30
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(diagnostics, forKey: .diagnostics)
        try c.encode(uploadPeakBps, forKey: .uploadPeakBps)
        try c.encode(pathUp, forKey: .pathUp)
        try c.encodeIfPresent(viaMissing, forKey: .viaMissing)
        try c.encode(viaVPN, forKey: .viaVPN)
        try c.encode(captivePortal, forKey: .captivePortal)
        try c.encodeIfPresent(sincePauseS, forKey: .sincePauseS)
    }

    func last(_ role: Role) -> ProbeDetails? { diagnostics.first { $0.role == role }?.last }

    /// spec rules/verdict.md, "Captive portal signal": the OS says so, or the Captive-portal
    /// member's last result isn't an empty 204. Nothing else implies a portal.
    public var portalSignal: Bool {
        if captivePortal { return true }
        guard let last = last(.captivePortal) else { return false }
        return (last.httpStatus ?? 204) != 204 || (last.bodyBytes ?? 0) != 0
    }
}

public enum Verdict {
    /// Findings, most severe first. Never empty. With Diagnostics off there is no Verdict at
    /// all: the caller doesn't evaluate.
    public static func evaluate(_ input: VerdictInput) -> [Finding] {
        var findings: [Finding]
        if !input.pathUp {
            // With no network path, Offline replaces every network and DNS rule.
            findings = [Finding(rule: .offline, domain: .offline, severity: .crit, headline: "No network connection")]
        } else if let via = input.viaMissing {
            findings = [Finding(rule: .offline, domain: .offline, severity: .crit, headline: "\(via) not connected")]
        } else if resuming(input) {
            // Right after a Pause no Probe has stats yet: a resume never reads as a fault.
            findings = [Finding(rule: .resuming, domain: .paused, severity: .ok, headline: "Resuming measurements")]
        } else {
            let network = networkFindings(input)
            // Rule 1 stops every other network rule, the DNS rule included (vector lan-down).
            let lanDown = network.first?.domain == .lan && network.first?.severity == .crit
            // A portal hijacks DNS too, so the DNS rule doesn't run behind one.
            findings = network + (lanDown || input.portalSignal ? [] : dnsFindings(input))
        }
        findings += localFindings(input)
        if findings.isEmpty { return [.allClear] }
        // Stable: ties keep rule order.
        findings = findings.enumerated()
            .sorted { ($0.element.severity, $0.offset) < ($1.element.severity, $1.offset) }
            .map(\.element)
        return findings
    }

    /// A network member with its stats.
    private struct P {
        var role: Role
        var host: String
        /// The member's URL as written, which headlines name (spec ADR 0006).
        var url: String
        var stat: ProbeStats
        /// A Gateway or Internet member only counts once it has a baseline or has recorded loss.
        var counts: Bool { stat.baselineMs != nil || stat.loss > 0 }
    }

    private static func members(_ input: VerdictInput, where keep: (Role) -> Bool) -> [P] {
        input.diagnostics.compactMap { m in
            keep(m.role) ? m.stat.map { P(role: m.role, host: m.url.host, url: m.url.url, stat: $0) } : nil
        }
    }

    /// rules/verdict.md, "Resuming": no Gateway or Internet member is present, within a window of a Pause.
    private static func resuming(_ input: VerdictInput) -> Bool {
        guard let since = input.sincePauseS, since < input.windowS else { return false }
        return members(input) { $0 == .gateway || $0.isInternet }.isEmpty
    }

    private static func networkFindings(_ input: VerdictInput) -> [Finding] {
        let gateway = members(input) { $0 == .gateway }.filter(\.counts)
        var internet = members(input, where: \.isInternet).filter(\.counts)
        let gatewayLoss = gateway.map(\.stat.loss).max()
        var out: [Finding] = []

        // 1
        if let g = gatewayLoss, g >= 0.5, internet.allSatisfy({ $0.stat.loss >= 0.5 }) {
            return [Finding(rule: .gatewayUnreachable, domain: .lan, severity: .crit, headline: "Gateway unreachable: Wi-Fi or LAN problem")]
        }
        // 2
        if let g = gatewayLoss, g >= 0.05 {
            out.append(Finding(rule: .lanUnstable, domain: .lan, severity: .warn, headline: "Local network unstable: gateway losing \(pct(g))"))
        }
        // A sign-in page explains Internet loss; the family rules and rules 3–7 don't run.
        if input.portalSignal {
            return out + [Finding(rule: .captivePortal, domain: .captivePortal, severity: .warn, headline: "Sign-in page is blocking the internet")]
        }
        // One address family down while the other works: say so, then judge only the working one,
        // so a broken IPv6 path never reads as a remote host's problem.
        let v4 = internet.filter { $0.role.family == .ip4 }
        let v6 = internet.filter { $0.role.family == .ip6 }
        func bestLoss(_ ps: [P]) -> Double { ps.map(\.stat.loss).min() ?? 1 }
        func works(_ ps: [P]) -> Bool { ps.contains { $0.stat.loss < 0.05 } }
        // Through a VPN, what would blame the ISP or ping filtering is the tunnel or its exit.
        let vpn = input.viaVPN
        let blame: FaultDomain = vpn ? .vpn : .isp
        if !v4.isEmpty && !v6.isEmpty {
            if bestLoss(v6) >= 0.5 && works(v4) {
                out.append(Finding(rule: .ipv6Broken, domain: blame, severity: .warn, headline: vpn
                    ? "IPv6 broken; IPv4 works: VPN has no IPv6 route"
                    : "IPv6 broken; IPv4 works: ISP or router IPv6 problem"))
                internet = v4
            } else if bestLoss(v4) >= 0.5 && works(v6) {
                out.append(Finding(rule: .ipv4Broken, domain: blame, severity: .crit, headline: vpn
                    ? "IPv4 broken; IPv6 works: VPN has no IPv4 route"
                    : "IPv4 broken; IPv6 works: ISP or router IPv4 problem"))
                internet = v6
            }
        }

        guard !internet.isEmpty else { return out }

        // Worst and best compare loss as shown, a whole percent; among equals the first in
        // role order wins, so the headline doesn't flip between refreshes.
        func shown(_ p: P) -> Int { Int((p.stat.loss * 100).rounded()) }
        let best = internet.first { p in internet.allSatisfy { shown(p) <= shown($0) } }!
        let worst = internet.first { p in internet.allSatisfy { shown(p) >= shown($0) } }!
        let icmp = internet.filter(\.role.isICMP)
        let https = internet.filter { !$0.role.isICMP }
        // Rule 6 compares hosts, not members: ICMP lost to a host whose HTTPS is fine is not
        // that host's problem.
        let good = internet.first { $0.stat.loss < 0.05 && $0.host != worst.host }

        // 3–7: the first that matches wins.
        if best.stat.loss >= 0.5 && vpn {
            out.append(Finding(rule: .internetUnreachable, domain: .vpn, severity: .crit,
                               headline: "Internet unreachable through VPN: VPN or its exit problem"))
        } else if best.stat.loss >= 0.5 {
            out.append(Finding(rule: .internetUnreachable, domain: .isp, severity: .crit, headline: gateway.isEmpty
                ? "Internet unreachable, gateway not measured: ISP or WAN problem"
                : "Gateway OK, internet unreachable: ISP or WAN problem"))
        } else if !icmp.isEmpty, icmp.allSatisfy({ $0.stat.loss >= 0.5 }), https.contains(where: { $0.stat.loss < 0.05 }) {
            out.append(vpn
                ? Finding(rule: .icmpFiltered, domain: .vpn, severity: .warn, headline: "ICMP blocked; TCP gets through: VPN filters ping")
                : Finding(rule: .icmpFiltered, domain: .icmpFiltering, severity: .warn,
                          headline: "ICMP blocked; TCP gets through: something filters ping"))
        } else if worst.stat.loss >= 0.05, internet.allSatisfy({ $0.stat.loss >= 0.05 }) {
            let prefix = gateway.isEmpty ? "" : "Gateway OK, "
            out.append(Finding(rule: .ispLoss, domain: blame, severity: worst.stat.loss >= 0.2 ? .crit : .warn, headline: vpn
                ? "\(worst.url) losing \(pct(worst.stat.loss)) through VPN: VPN or its exit problem"
                : "\(prefix)\(worst.url) losing \(pct(worst.stat.loss)): ISP problem"))
        } else if worst.stat.loss >= 0.05, let good {
            out.append(Finding(rule: .remoteLoss, domain: .remote, severity: .warn, headline:
                "\(worst.url) losing \(pct(worst.stat.loss)), \(good.url) fine: problem is on their side"))
        } else if let up = input.last(.net)?.up, up > 1_000_000, up >= 0.8 * input.uploadPeakBps,
                  let p = internet.first(where: { p in
                      guard let rtt = p.stat.rttMs, let base = p.stat.baselineMs else { return false }
                      return rtt > 3 * base && rtt - base > 30
                  }) {
            out.append(Finding(rule: .uploadSaturated, domain: .selfSaturation, severity: .warn, headline:
                "Upload saturated (\(bytes(up))/s): \(ms(p.stat.rttMs!)) ms vs \(ms(p.stat.baselineMs!)) ms normal"))
        }
        return out
    }

    private static func dnsFindings(_ input: VerdictInput) -> [Finding] {
        func bad(_ p: P) -> Bool { p.stat.loss >= 0.3 || (p.stat.rttMs ?? 0) > 250 }
        guard let system = members(input, where: { $0 == .systemDNS }).first, bad(system) else { return [] }
        var headline = system.stat.loss >= 0.3
            ? "Your DNS server is losing \(pct(system.stat.loss))"
            : "Your DNS server is slow (\(ms(system.stat.rttMs!)) ms)"
        if let direct = members(input, where: { $0 == .directDNS }).first, !bad(direct) {
            headline += "; \(direct.url) answers fine"
        }
        return [Finding(rule: .dns, domain: .dns, severity: .warn, headline: headline)]
    }

    /// spec rules/verdict.md, "Local rules": each reads its member's last successful result.
    /// 4 096 000 B/s is 1000 pages/s of 4 KiB.
    private static func localFindings(_ input: VerdictInput) -> [Finding] {
        var out: [Finding] = []
        if let cpu = input.last(.cpu)?.busy, cpu >= 90 {
            out.append(Finding(rule: .cpuPinned, domain: .localLoad, severity: .crit, headline: "CPU pinned at \(whole(cpu))%"))
        }
        let memory = input.last(.memory)
        if memory?.pressure == .critical {
            out.append(Finding(rule: .memoryExhausted, domain: .localLoad, severity: .crit, headline: "Memory nearly exhausted"))
        } else if let rate = memory?.pageIns, rate >= 4_096_000 {
            out.append(Finding(rule: .paging, domain: .localLoad, severity: .warn, headline: "Paging heavily: \(bytes(rate))/s from disk"))
        }
        // The busiest saturated disk; on a tie, the first listed.
        var worst: ProbeDetails.Disk?
        for d in input.last(.disk)?.disks ?? [] where d.busy >= 90 && d.responseMs >= 50 && d.busy > (worst?.busy ?? -1) { worst = d }
        if let disk = worst {
            out.append(Finding(rule: .diskSaturated, domain: .localLoad, severity: .warn,
                               headline: "Disk saturated: \(whole(disk.busy))% busy, \(whole(disk.responseMs)) ms response"))
        }
        return out
    }

    // Formatting
    static func whole(_ x: Double) -> String { String(Int(x.rounded())) }
    static func pct(_ fraction: Double) -> String { "\(whole(fraction * 100))%" }
    static func ms(_ x: Double) -> String { whole(x) }
    static func bytes(_ b: Double) -> String {
        switch b {
        case 1e9...: String(format: "%.1f GB", b / 1e9)
        case 1e6...: String(format: "%.1f MB", b / 1e6)
        case 1e3...: "\(whole(b / 1e3)) kB"
        default: "\(whole(b)) B"
        }
    }
}
