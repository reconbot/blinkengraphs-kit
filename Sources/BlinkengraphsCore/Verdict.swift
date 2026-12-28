// rules/verdict.md
import Foundation

public enum FaultDomain: String, Codable, Sendable {
    /// `internet`: on the way there, where the LAN and the ISP can't be told apart.
    case localLoad = "LocalLoad", lan = "Lan", isp = "Isp", internet = "Internet", dns = "Dns", remote = "Remote"
    case icmpFiltering = "IcmpFiltering", selfSaturation = "SelfSaturation", offline = "Offline", vpn = "Vpn"
    case captivePortal = "CaptivePortal", clear = "Clear", paused = "Paused", checking = "Checking"
}

/// Declared most severe first; `Comparable` sorts in that order.
public enum Severity: String, Codable, Comparable, Sendable {
    case crit = "Crit", warn = "Warn", ok = "Ok"

    private var rank: Int { switch self { case .crit: 0; case .warn: 1; case .ok: 2 } }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

/// The rule a Finding came from, by its Settling id (spec rules/verdict.md, "Settling"), or the
/// state it speaks for: the first three. Declared in the spec's order, which ties follow.
public enum Rule: String, Codable, CaseIterable, Comparable, Sendable {
    case offline, resuming, checking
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
    /// Whether the traffic goes through a VPN tunnel; absent in a vector means false.
    public var viaVPN: Bool
    /// Whether the OS reports a captive network; absent in a vector means false.
    public var captivePortal: Bool

    public init(diagnostics: [Member], uploadPeakBps: Double = 0, viaVPN: Bool = false, captivePortal: Bool = false) {
        self.diagnostics = diagnostics; self.uploadPeakBps = uploadPeakBps
        self.viaVPN = viaVPN; self.captivePortal = captivePortal
    }

    enum CodingKeys: String, CodingKey {
        case diagnostics, uploadPeakBps = "upload_peak_bps", viaVPN = "via_vpn", captivePortal = "captive_portal"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        diagnostics = try c.decode([Member].self, forKey: .diagnostics)
        uploadPeakBps = try c.decodeIfPresent(Double.self, forKey: .uploadPeakBps) ?? 0
        viaVPN = try c.decodeIfPresent(Bool.self, forKey: .viaVPN) ?? false
        captivePortal = try c.decodeIfPresent(Bool.self, forKey: .captivePortal) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(diagnostics, forKey: .diagnostics)
        try c.encode(uploadPeakBps, forKey: .uploadPeakBps)
        try c.encode(viaVPN, forKey: .viaVPN)
        try c.encode(captivePortal, forKey: .captivePortal)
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
    /// The rules' Findings for one moment, most severe first; never empty. They assume a network
    /// path and measurements: `VerdictMachine` decides whether there is a network to judge.
    public static func evaluate(_ input: VerdictInput) -> [Finding] {
        let findings = run(input).findings
        // Stable: ties keep rule order.
        return findings.isEmpty ? [.allClear] : findings.enumerated()
            .sorted { ($0.element.severity, $0.offset) < ($1.element.severity, $1.offset) }
            .map(\.element)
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
