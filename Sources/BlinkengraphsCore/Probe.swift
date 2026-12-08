// spec rules/probe.md: a Probe is a URL, and its normalized URL is its identity.
import Foundation

public struct Probe: Hashable, Sendable {
    public enum Scheme: String, CaseIterable, Sendable {
        case icmp, tcp, dns, http, https, trace, `public`, cpu, memory, disk, net

        public var isLocal: Bool { [.cpu, .memory, .disk, .net].contains(self) }

        var defaultPort: Int? {
            switch self {
            case .http: 80
            case .https: 443
            case .dns: 53
            default: nil
            }
        }

        /// The series a Probe of this scheme yields: a local Probe's Metrics, or `latency` and
        /// `loss` (spec rules/probe.md, "Options").
        public var series: [String] {
            switch self {
            case .cpu: ["busy", "kernel", "run_queue"]
            case .memory: ["pressure", "commit", "page_ins"]
            case .disk: ["busy", "response_ms"]
            case .net: ["down", "up", "errors", "discards"]
            default: [Probe.latency, Probe.loss]
            }
        }
    }

    public enum Family: String, Sendable { case auto, ip4, ip6 }

    public static let latency = "latency"
    public static let loss = "loss"
    public static let gateway = "gateway"
    public static let system = "system"

    public let scheme: Scheme
    /// Lowercased for a network Probe, an IPv6 literal in RFC 5952 form without its brackets;
    /// as given for a disk or an adapter; empty for `cpu` and `memory`.
    public let host: String
    /// Nil at the scheme's default.
    public let port: Int?
    /// `/…` for `http` and `https`, empty otherwise.
    public let path: String
    /// Parameters away from their defaults.
    public let parameters: [String: String]

    /// The normalized URL.
    public var url: String {
        var out = "\(scheme.rawValue)://" + (host.contains(":") ? "[\(host)]" : host)
        if let port { out += ":\(port)" }
        out += path
        if !parameters.isEmpty {
            out += "?" + parameters.keys.sorted().map { "\($0)=\(parameters[$0]!)" }.joined(separator: "&")
        }
        return out
    }

    /// The IP version of an address-literal host.
    public var literalFamily: Family? {
        if host.contains(":") { return .ip6 }
        return scheme.isLocal || PublicAddress.canonical(host) == nil ? nil : .ip4
    }

    /// `auto` takes the first address the OS resolver returns.
    public var family: Family {
        if scheme == .public { return Family(rawValue: host) ?? .auto }
        return literalFamily ?? parameters["family"].flatMap(Family.init) ?? .auto
    }

    /// The adapter this Probe is set to; nil follows the default route.
    public var via: String? { parameters["via"] }
    public var isGateway: Bool { !scheme.isLocal && host == Self.gateway }
    /// `dns://system`: the OS resolver, asked a random name.
    public var isSystemDNS: Bool { scheme == .dns && host == Self.system }
    /// A name the OS resolver must look up before the Probe can send.
    public var needsLookup: Bool {
        !scheme.isLocal && scheme != .public && literalFamily == nil && !isGateway && !isSystemDNS
    }
    /// The name a `dns` Probe asks its host for; nil means `defaults.json` `dns_query_name`.
    public var queryName: String? { parameters["name"] }
    public var recordType: String { parameters["type"] ?? "A" }
    /// The port of a `proto=tcp:<port>` Hop Trace; nil traces with ICMP.
    public var traceTCPPort: Int? { parameters["proto"].flatMap { Int($0.dropFirst(4)) } }

    /// The same Probe on another adapter; `auto` or nil follows the default route.
    public func with(via: String?) -> Probe {
        guard !scheme.isLocal else { return self }
        var p = parameters
        p["via"] = via == "auto" ? nil : via
        return Probe(scheme: scheme, host: host, port: port, path: path, parameters: p)
    }

    /// The same Probe held to one IP version, or nil when its host is a literal of the other.
    public func with(family: Family) -> Probe? {
        guard !scheme.isLocal, scheme != .public else { return self }
        if let literal = literalFamily { return family == .auto || literal == family ? self : nil }
        var p = parameters
        p["family"] = family == .auto ? nil : family.rawValue
        return Probe(scheme: scheme, host: host, port: port, path: path, parameters: p)
    }

    private init(scheme: Scheme, host: String, port: Int?, path: String, parameters: [String: String]) {
        self.scheme = scheme; self.host = host; self.port = port; self.path = path; self.parameters = parameters
    }

    /// Normalizes `text`, or refuses it (spec rules/probe.md, "Normalizing";
    /// `vectors/probe-url/normalize.json`). A DNS `name` equal to `dnsQueryName` is dropped.
    public init?(_ text: String, dnsQueryName: String? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sep = text.range(of: "://"), let scheme = Scheme(rawValue: text[..<sep.lowerBound].lowercased()) else { return nil }
        var rest = text[sep.upperBound...]
        var query: Substring?
        if let q = rest.firstIndex(of: "?") {
            query = rest[rest.index(after: q)...]
            rest = rest[..<q]
        }
        let slash = rest.firstIndex(of: "/") ?? rest.endIndex
        let authority = String(rest[..<slash]), path = String(rest[slash...])
        guard !authority.contains("@"), !authority.contains(" ") else { return nil }

        if scheme.isLocal {
            // Local Probes take no parameters, no port and no path.
            guard query == nil, path.isEmpty || path == "/" else { return nil }
            let host: String
            switch scheme {
            case .disk: host = authority.isEmpty ? "all" : authority
            case .net: host = authority.isEmpty ? "auto" : authority
            default:
                guard authority.isEmpty else { return nil }
                host = ""
            }
            self.init(scheme: scheme, host: host, port: nil, path: "", parameters: [:])
            return
        }

        // Host and port.
        var host: String, portText: Substring?
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]"),
                  let v6 = PublicAddress.canonical(String(authority[authority.index(after: authority.startIndex)..<close])),
                  v6.contains(":") else { return nil }
            host = v6
            let after = authority[authority.index(after: close)...]
            guard after.isEmpty || after.hasPrefix(":") else { return nil }
            portText = after.isEmpty ? nil : after.dropFirst()
        } else {
            // A bare IPv6 literal lacks its brackets.
            let parts = authority.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count <= 2 else { return nil }
            host = parts[0].lowercased()
            portText = parts.count == 2 ? parts[1] : nil
            if let v4 = PublicAddress.canonical(host) { host = v4 } else if !Self.isName(host) { return nil }
        }
        var port: Int?
        if let portText {
            guard let n = Int(portText), (1...65535).contains(n), portText.allSatisfy(\.isNumber) else { return nil }
            port = n
        }
        let literal: Family? = host.contains(":") ? .ip6 : PublicAddress.canonical(host) != nil ? .ip4 : nil

        switch scheme {
        case .public:
            guard host == "ip4" || host == "ip6", port == nil else { return nil }
        case .tcp:
            guard port != nil else { return nil }
        case .icmp, .trace:
            guard port == nil else { return nil }
        default: break
        }
        if host == Self.system { guard scheme == .dns, port == nil else { return nil } }
        if port == scheme.defaultPort { port = nil }

        let isHTTP = scheme == .http || scheme == .https
        guard isHTTP || path.isEmpty || path == "/" else { return nil }

        // Parameters: known, taken by this scheme, inside their values; defaults dropped.
        var parameters: [String: String] = [:]
        for pair in (query ?? "").split(separator: "&") {
            guard let eq = pair.firstIndex(of: "=") else { return nil }
            let key = String(pair[..<eq])
            var value = String(pair[pair.index(after: eq)...])
            guard !value.isEmpty, parameters[key] == nil else { return nil }
            var isDefault = false
            switch key {
            case "family":
                value = value.lowercased()
                guard scheme != .public, let family = Family(rawValue: value) else { return nil }
                if let literal, family != .auto, family != literal { return nil }
                isDefault = family == .auto || literal != nil
            case "via":
                isDefault = value == "auto"
            case "name":
                value = value.lowercased()
                guard scheme == .dns, host != Self.system, Self.isName(value) else { return nil }
                isDefault = value == dnsQueryName?.lowercased()
            case "type":
                value = value.uppercased()
                guard scheme == .dns, value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
                isDefault = value == "A"
            case "proto":
                value = value.lowercased()
                guard scheme == .trace else { return nil }
                if value != "icmp" {
                    guard value.hasPrefix("tcp:"), let p = Int(value.dropFirst(4)), (1...65535).contains(p) else { return nil }
                    value = "tcp:\(p)"
                }
                isDefault = value == "icmp"
            default:
                return nil
            }
            // A placeholder keeps a repeated default from slipping past the duplicate check.
            parameters[key] = isDefault ? "" : value
        }
        self.init(scheme: scheme, host: host, port: port, path: isHTTP ? (path.isEmpty ? "/" : path) : "",
                  parameters: parameters.filter { !$0.value.isEmpty })
    }

    /// A host name in RFC 1123 labels, `gateway` and `system` included. An all-numeric name
    /// would be a malformed address.
    static func isName(_ text: String) -> Bool {
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        guard text.count <= 253, !labels.isEmpty, labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 }) else { return false }
        guard labels.contains(where: { $0.contains { !$0.isNumber } }) else { return false }
        return labels.allSatisfy { label in
            label.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" || $0 == "_" }
                && label.first != "-" && label.last != "-"
        }
    }
}

extension Probe: Codable, CustomStringConvertible {
    public var description: String { url }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let probe = Probe(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a Probe URL: \(text)"))
        }
        self = probe
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(url)
    }
}
