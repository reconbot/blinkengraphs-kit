// defaults.json and tokens/*.json, bundled from the pinned spec.
// rules/defaults.md: platform overrides merge over the shared defaults.
import Foundation

public struct Defaults: Decodable, Sendable {
    public struct History: Decodable, Sendable {
        public struct ArchiveDefaults: Decodable, Sendable {
            public var stepS: Int
            public var rows: Int
            enum CodingKeys: String, CodingKey { case stepS = "step_s", rows }
        }
        public var rawMinutes: Int
        public var recentWindowS: Int
        /// The shorter window latency reads (rules/probe-stats.md, "Stats").
        public var latencyWindowS: Int
        /// Desktops only (rules/history.md, "Wake delay").
        public var wakeDelayS: Int
        /// A1, A2 and A3, finest first (rules/history.md, "Archives").
        public var archives: [ArchiveDefaults]
        enum CodingKeys: String, CodingKey {
            case rawMinutes = "raw_minutes", recentWindowS = "recent_window_s"
            case latencyWindowS = "latency_window_s", wakeDelayS = "wake_delay_s", archives
        }
    }

    public struct HopTraceDefaults: Decodable, Sendable {
        public var maxTtl: Int
        public var hopWindow: Int
        /// How many of a Hop's newest results its p95 reads.
        public var latencyWindow: Int
        public var fullSweepEveryS: Int
        /// Show Hop names from reverse DNS (rules/hop-trace.md, "Names").
        public var reverseDns: Bool
        enum CodingKeys: String, CodingKey {
            case maxTtl = "max_ttl", hopWindow = "hop_window", latencyWindow = "latency_window", fullSweepEveryS = "full_sweep_every_s"
            case reverseDns = "reverse_dns"
        }
    }

    /// spec rules/public-address.md
    public struct PublicAddressDefaults: Decodable, Sendable {
        public var dnsName: String
        public var dnsServer: String
        /// One URL per IP version; each host has addresses of that version only, so DNS picks it.
        public var httpsURLIPv4: String
        public var httpsURLIPv6: String
        enum CodingKeys: String, CodingKey {
            case dnsName = "dns_name", dnsServer = "dns_server", httpsURLIPv4 = "https_url_ipv4",
                 httpsURLIPv6 = "https_url_ipv6"
        }
        public func httpsURL(_ family: IPFamily) -> String { family == .ipv6 ? httpsURLIPv6 : httpsURLIPv4 }
    }

    /// The Light Theme and the Dark Theme, by id (spec tokens/README.md, "Themes").
    public struct ThemeChoice: Codable, Equatable, Sendable {
        public var light: String
        public var dark: String
        public init(light: String, dark: String) { self.light = light; self.dark = dark }
    }

    public var diagnostics: Diagnostics
    /// The user's groups as a new config starts: one, "Default", empty.
    public var probeGroups: [ProbeGroup]
    public var history: History
    public var hopTrace: HopTraceDefaults
    public var maxTimeoutMs: Int
    public var dnsQueryName: String
    /// `dns://system` resolves random names under it (spec rules/probe.md, "DNS").
    public var systemDNSDomain: String
    /// The Appearance until the user picks one in Settings.
    public var appearance: Appearance
    public var theme: ThemeChoice
    /// What a history graph point shows until the user picks one in Settings (rules/graph-aggregate.md).
    public var graphAggregate: Aggregate
    /// The latency a Probe's card shows until the user picks one (rules/probe-stats.md, "Shown latency").
    public var readoutAggregate: Aggregate
    public var publicAddress: PublicAddressDefaults
    /// rules/verdict.md, "Settling"
    public var verdict: SettlingTiming

    enum CodingKeys: String, CodingKey {
        case diagnostics, probeGroups = "probe_groups", history, hopTrace = "hop_trace"
        case maxTimeoutMs = "max_timeout_ms", dnsQueryName = "dns_query_name", systemDNSDomain = "system_dns_domain"
        case appearance, theme, graphAggregate = "graph_aggregate", readoutAggregate = "readout_aggregate"
        case publicAddress = "public_address", verdict
    }

    public var probeConfig: ProbeConfig { ProbeConfig(diagnostics: diagnostics, groups: probeGroups) }

    /// The spec's shared defaults with this platform's `defaults.override.json` merged over them.
    public static func decode(_ shared: Data, override: Data = Data("{}".utf8)) throws -> Defaults {
        let merged = DefaultsMerge.merge(try JSONSerialization.jsonObject(with: shared),
                                         try JSONSerialization.jsonObject(with: override))
        return try JSONDecoder().decode(Defaults.self, from: JSONSerialization.data(withJSONObject: merged))
    }

    /// A Probe URL as a user typed it, normalized against these defaults; nil when refused.
    public func probe(_ text: String) -> Probe? { Probe(text, dnsQueryName: dnsQueryName) }
}

/// CONTEXT.md "Appearance": the color set the app draws with. `system` follows the OS.
public enum Appearance: String, CaseIterable, Codable, Sendable {
    case system, light, dark
}

public struct RGB: Equatable, Sendable {
    public var r: Double, g: Double, b: Double

    public init?(hex: String) {
        let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        r = Double((v >> 16) & 0xff) / 255; g = Double((v >> 8) & 0xff) / 255; b = Double(v & 0xff) / 255
    }
}

/// W3C design tokens, looked up by dotted path.
public struct Tokens: Sendable, Equatable {
    private var colors: [String: RGB] = [:]
    private var numbers: [String: Double] = [:]
    private var strings: [String: String] = [:]

    public static func decode(_ data: Data) throws -> Tokens {
        Tokens(try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:])
    }

    init(_ root: [String: Any], prefix: [String] = []) {
        func walk(_ node: [String: Any], _ path: [String]) {
            if let type = node["$type"] as? String {
                let key = path.joined(separator: ".")
                switch type {
                case "color": colors[key] = (node["$value"] as? String).flatMap(RGB.init(hex:))
                case "number": numbers[key] = (node["$value"] as? NSNumber)?.doubleValue
                default: strings[key] = node["$value"] as? String
                }
                return
            }
            for (k, v) in node where !k.hasPrefix("$") { if let child = v as? [String: Any] { walk(child, path + [k]) } }
        }
        walk(root, prefix)
    }

    /// Full dotted path, such as `color.severity.crit` or `threshold.meter-warn`.
    public func color(_ path: String) -> RGB? { colors[path] }
    public func number(_ path: String) -> Double? { numbers[path] }
    public func string(_ path: String) -> String? { strings[path] }

    /// These tokens with every path `base` has and these lack.
    public func over(_ base: Tokens) -> Tokens {
        var out = base
        out.colors.merge(colors) { $1 }
        out.numbers.merge(numbers) { $1 }
        out.strings.merge(strings) { $1 }
        return out
    }
}

public enum DefaultsMerge {
    /// Objects merge key by key, a `null` member removes the key, anything else replaces whole.
    public static func merge(_ base: Any, _ override: Any) -> Any {
        guard var b = base as? [String: Any], let o = override as? [String: Any] else { return override }
        for (k, v) in o {
            if v is NSNull { b[k] = nil } else { b[k] = merge(b[k] ?? NSNull(), v) }
        }
        return b
    }
}
