// spec rules/records.md: what a platform writes for scripts, one shape on every platform.
import Foundation

/// A JSON value as records write it: no `null`, since a key with no value is left out.
public enum RecordValue: Equatable, Sendable, Decodable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([RecordValue])
    case object([String: RecordValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([RecordValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: RecordValue].self)) }
    }

    /// Compact, keys sorted, numbers as `Records.number` writes them.
    public var json: String {
        switch self {
        case .string(let s): Records.quoted(s)
        case .number(let d): Records.number(d)
        case .bool(let b): b ? "true" : "false"
        case .array(let a): "[" + a.map(\.json).joined(separator: ",") + "]"
        case .object(let o):
            "{" + o.keys.sorted().map { Records.quoted($0) + ":" + o[$0]!.json }.joined(separator: ",") + "}"
        }
    }

    public var string: String? {
        switch self { case .string(let s): s; default: nil }
    }
    public var number: Double? {
        switch self { case .number(let d): d; default: nil }
    }
    public var object: [String: RecordValue]? {
        switch self { case .object(let o): o; default: nil }
    }
}

/// When a record says something happened: Unix milliseconds, written to the second unless
/// `fine` (spec rules/records.md, "Times").
public struct RecordTime: Equatable, Sendable {
    public var ms: Int64
    public var fine: Bool

    public static func seconds(_ s: Int) -> RecordTime { RecordTime(ms: Int64(s) * 1000, fine: false) }
    public static func milliseconds(_ ms: Int64) -> RecordTime { RecordTime(ms: ms, fine: true) }

    /// RFC 3339 in UTC: `2026-12-14T13:00:01Z`, or `2026-12-14T13:00:01.250Z` when fine.
    public var rfc3339: String {
        let secs = ms.floorDiv(1000)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                   from: Date(timeIntervalSince1970: TimeInterval(secs)))
        func two(_ v: Int?) -> String { String(format: "%02ld", v ?? 0) }
        let base = String(format: "%04ld", c.year ?? 0) + "-\(two(c.month))-\(two(c.day))T\(two(c.hour)):\(two(c.minute)):\(two(c.second))"
        return fine ? base + String(format: ".%03ldZ", Int(ms - secs * 1000)) : base + "Z"
    }

    /// Reads both shapes; readers accept either.
    public init?(rfc3339 s: String) {
        guard s.hasSuffix("Z"), let t = s.firstIndex(of: "T") else { return nil }
        let date = s[..<t].split(separator: "-").compactMap { Int($0) }
        let time = s[s.index(after: t)..<s.index(before: s.endIndex)]
        let (hms, frac) = time.contains(".")
            ? (String(time.split(separator: ".")[0]), String(time.split(separator: ".")[1])) : (String(time), nil)
        let clock = hms.split(separator: ":").compactMap { Int($0) }
        guard date.count == 3, clock.count == 3 else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let d = cal.date(from: DateComponents(year: date[0], month: date[1], day: date[2],
                                                    hour: clock[0], minute: clock[1], second: clock[2]))
        else { return nil }
        var ms = Int64(d.timeIntervalSince1970) * 1000
        if let f = frac {
            guard (1...3).contains(f.count), let v = Int64(f.padding(toLength: 3, withPad: "0", startingAt: 0)) else { return nil }
            ms += v
        }
        self.init(ms: ms, fine: frac != nil)
    }

    public init(ms: Int64, fine: Bool) { self.ms = ms; self.fine = fine }
}

private extension Int64 {
    func floorDiv(_ d: Int64) -> Int64 { self >= 0 ? self / d : -((-self + d - 1) / d) }
}

/// One record a platform writes: JSON Lines or CSV.
public enum Record: Equatable, Sendable {
    case result(ResultRecord)
    case skipped(SkippedRecord)
    case verdict(VerdictRecord)
    case row(RowRecord)

    public var value: RecordValue {
        switch self {
        case .result(let r): r.value
        case .skipped(let r): r.value
        case .verdict(let r): r.value
        case .row(let r): r.value
        }
    }

    /// One JSON Lines line, ending in `\n`.
    public var jsonLine: String { value.json + "\n" }

    /// One CSV line under `Records.resultHeader` or `Records.rowHeader`; nil for a Verdict,
    /// which is JSON only.
    public var csvLine: String? {
        let o = value.object!
        let columns: [String]
        switch self {
        case .result, .skipped: columns = Records.resultColumns
        case .row: columns = Records.rowColumns
        case .verdict: return nil
        }
        return columns.map { o[$0].map(Records.csvField) ?? "" }.joined(separator: ",") + "\n"
    }

    /// A record as a reader parses one; nil when it isn't one of these.
    public init?(_ v: RecordValue) {
        guard let o = v.object, let kind = o["record"]?.string else { return nil }
        switch kind {
        case "result": guard let r = ResultRecord(o) else { return nil }; self = .result(r)
        case "skipped": guard let r = SkippedRecord(o) else { return nil }; self = .skipped(r)
        case "verdict": guard let r = VerdictRecord(o) else { return nil }; self = .verdict(r)
        case "row": guard let r = RowRecord(o) else { return nil }; self = .row(r)
        default: return nil
        }
    }
}

public enum Records {
    public static let resultColumns = ["record", "at", "probe", "status", "rtt_ms", "reason", "details"]
    public static let rowColumns = ["record", "key", "interface", "gateway", "archive", "start", "step_s",
                                    "n", "lost", "sum", "min", "max", "loss", "avg", "p50", "p95", "p99"]
    public static var resultHeader: String { resultColumns.joined(separator: ",") + "\n" }
    public static var rowHeader: String { rowColumns.joined(separator: ",") + "\n" }

    /// A whole number without a fraction; any other the shortest decimal that reads back as
    /// the same Double, which Swift's description is.
    public static func number(_ d: Double) -> String {
        if d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
        return "\(d)"
    }

    static func quoted(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where u.value < 0x20: out += String(format: "\\u%04x", u.value)
            default: out.unicodeScalars.append(u)
            }
        }
        return out + "\""
    }

    /// RFC 4180: quoted when it holds a comma, a double quote or a line break.
    static func csvField(_ v: RecordValue) -> String {
        let text: String
        switch v {
        case .string(let s): text = s
        case .number(let d): text = number(d)
        case .bool(let b): text = b ? "true" : "false"
        case .array, .object: text = v.json
        }
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// One Round of a Probe (spec rules/records.md, "Result").
public struct ResultRecord: Equatable, Sendable {
    public enum Status: String, Sendable { case success, failure }
    public var at: RecordTime
    /// The Probe's normalized URL.
    public var probe: String
    public var status: Status
    /// Whole ms when bound for History; a command line may keep the fraction it measured.
    public var rttMs: Double?
    /// On a failure: `timeout`, or the error.
    public var reason: String?
    /// The scheme's details; an empty object when it has none.
    public var details: [String: RecordValue]

    public init(at: RecordTime, probe: String, status: Status, rttMs: Double? = nil, reason: String? = nil,
                details: [String: RecordValue] = [:]) {
        self.at = at; self.probe = probe; self.status = status; self.rttMs = rttMs
        self.reason = reason; self.details = details
    }

    init?(_ o: [String: RecordValue]) {
        guard let at = o["at"]?.string.flatMap(RecordTime.init(rfc3339:)), let probe = o["probe"]?.string,
              let status = o["status"]?.string.flatMap(Status.init(rawValue:)) else { return nil }
        self.init(at: at, probe: probe, status: status, rttMs: o["rtt_ms"]?.number, reason: o["reason"]?.string,
                  details: o["details"]?.object ?? [:])
    }

    var value: RecordValue {
        var o: [String: RecordValue] = ["record": .string("result"), "at": .string(at.rfc3339),
                                        "probe": .string(probe), "status": .string(status.rawValue),
                                        "details": .object(details)]
        if let rttMs { o["rtt_ms"] = .number(rttMs) }
        if let reason { o["reason"] = .string(reason) }
        return .object(o)
    }
}

/// A Round in which a Probe sent nothing, and why (spec rules/records.md, "Result").
public struct SkippedRecord: Equatable, Sendable {
    public enum Reason: String, Sendable { case denied, unresolved, noRoute = "no_route" }
    public var at: RecordTime
    public var probe: String
    public var reason: Reason

    public init(at: RecordTime, probe: String, reason: Reason) { self.at = at; self.probe = probe; self.reason = reason }

    init?(_ o: [String: RecordValue]) {
        guard let at = o["at"]?.string.flatMap(RecordTime.init(rfc3339:)), let probe = o["probe"]?.string,
              let reason = o["reason"]?.string.flatMap(Reason.init(rawValue:)) else { return nil }
        self.init(at: at, probe: probe, reason: reason)
    }

    var value: RecordValue {
        .object(["record": .string("skipped"), "at": .string(at.rfc3339), "probe": .string(probe),
                 "reason": .string(reason.rawValue)])
    }
}

/// The Verdict shown, after Settling (spec rules/records.md, "Verdict"). Empty `findings`
/// means Diagnostics is off.
public struct VerdictRecord: Equatable, Sendable {
    public var at: RecordTime
    public var findings: [Finding]

    public init(at: RecordTime, findings: [Finding]) { self.at = at; self.findings = findings }

    init?(_ o: [String: RecordValue]) {
        guard let at = o["at"]?.string.flatMap(RecordTime.init(rfc3339:)),
              case .array(let list)? = o["findings"] else { return nil }
        var findings: [Finding] = []
        for v in list {
            guard let f = v.object, let domain = f["domain"]?.string.flatMap(FaultDomain.init(rawValue:)),
                  let severity = f["severity"]?.string.flatMap(Severity.init(rawValue:)),
                  let headline = f["headline"]?.string else { return nil }
            findings.append(Finding(rule: f["rule"]?.string.flatMap(Rule.init(rawValue:)), domain: domain,
                                    severity: severity, headline: headline))
        }
        self.init(at: at, findings: findings)
    }

    var value: RecordValue {
        .object(["record": .string("verdict"), "at": .string(at.rfc3339), "findings": .array(findings.map { f in
            var o: [String: RecordValue] = ["domain": .string(f.domain.rawValue), "severity": .string(f.severity.rawValue),
                                            "headline": .string(f.headline)]
            if let r = f.rule { o["rule"] = .string(r.rawValue) }
            return .object(o)
        })])
    }
}

/// One Row of an Archive, as a History export writes it (spec rules/records.md, "Export Row").
public struct RowRecord: Equatable, Sendable {
    /// `<url>#<series>`
    public var key: String
    public var interface: String
    public var gateway: String?
    /// `A1`, `A2` or `A3`
    public var archive: String
    /// The step's start, Unix seconds.
    public var start: Int
    public var stepS: Int
    public var n: Int
    /// Network Probes only.
    public var lost: Int?
    public var sum: Double
    /// Left out with `n` 0, as are the aggregates.
    public var min: Double?
    public var max: Double?
    public var avg: Double?
    public var p50: Double?
    public var p95: Double?
    public var p99: Double?

    /// `lost / (n + lost)`, network Probes only.
    public var loss: Double? { lost.map { n + $0 == 0 ? 0 : Double($0) / Double(n + $0) } }

    public init(key: String, interface: String, gateway: String?, archive: String, start: Int, stepS: Int,
                n: Int, lost: Int?, sum: Double, min: Double?, max: Double?,
                avg: Double?, p50: Double?, p95: Double?, p99: Double?) {
        self.key = key; self.interface = interface; self.gateway = gateway; self.archive = archive
        self.start = start; self.stepS = stepS; self.n = n; self.lost = lost; self.sum = sum
        self.min = min; self.max = max; self.avg = avg; self.p50 = p50; self.p95 = p95; self.p99 = p99
    }

    /// From a stored Row; `network` says whether its Probe counts losses.
    public init(key: String, interface: String, gateway: String?, archive: String, start: Int, stepS: Int,
                row: Row, network: Bool) {
        let some = row.n > 0
        self.init(key: key, interface: interface, gateway: gateway, archive: archive, start: start, stepS: stepS,
                  n: row.n, lost: network ? row.lost : nil, sum: row.sum,
                  min: some ? row.min : nil, max: some ? row.max : nil,
                  avg: row.value(.avg), p50: row.value(.p50), p95: row.value(.p95), p99: row.value(.p99))
    }

    init?(_ o: [String: RecordValue]) {
        guard let key = o["key"]?.string, let interface = o["interface"]?.string, let archive = o["archive"]?.string,
              let start = o["start"]?.string.flatMap(RecordTime.init(rfc3339:)), let step = o["step_s"]?.number,
              let n = o["n"]?.number, let sum = o["sum"]?.number else { return nil }
        self.init(key: key, interface: interface, gateway: o["gateway"]?.string, archive: archive,
                  start: Int(start.ms / 1000), stepS: Int(step), n: Int(n), lost: o["lost"]?.number.map { Int($0) },
                  sum: sum, min: o["min"]?.number, max: o["max"]?.number, avg: o["avg"]?.number,
                  p50: o["p50"]?.number, p95: o["p95"]?.number, p99: o["p99"]?.number)
    }

    var value: RecordValue {
        var o: [String: RecordValue] = ["record": .string("row"), "key": .string(key), "interface": .string(interface),
                                        "archive": .string(archive), "start": .string(RecordTime.seconds(start).rfc3339),
                                        "step_s": .number(Double(stepS)), "n": .number(Double(n)), "sum": .number(sum)]
        func put(_ k: String, _ v: Double?) { if let v { o[k] = .number(v) } }
        if let gateway { o["gateway"] = .string(gateway) }
        if let lost { o["lost"] = .number(Double(lost)) }
        put("min", min); put("max", max); put("loss", loss)
        put("avg", avg); put("p50", p50); put("p95", p95); put("p99", p99)
        return .object(o)
    }
}
