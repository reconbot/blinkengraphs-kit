// spec rules/episodes.md
import Foundation

/// One rule's stretch in the settled Verdict, kept as a recent event.
public struct Episode: Codable, Equatable, Sendable {
    public var rule: Rule
    public var domain: FaultDomain
    /// The worst it showed at.
    public var severity: Severity
    /// Its headline when it first showed at `severity`.
    public var headline: String
    /// Unix seconds of the first and last runs it showed.
    public var start: Int
    public var end: Int
    public var open: Bool
    /// The Link the Verdict was drawn from at `start`. Not in the vectors.
    public var link: String?

    public init(rule: Rule, domain: FaultDomain, severity: Severity, headline: String,
                start: Int, end: Int, open: Bool, link: String? = nil) {
        self.rule = rule; self.domain = domain; self.severity = severity; self.headline = headline
        self.start = start; self.end = end; self.open = open; self.link = link
    }
}

/// Every Episode kept, in the order they opened.
public struct Episodes: Sendable {
    public private(set) var list: [Episode]

    public init() { list = [] }

    /// Episodes as stored. One still open was cut short by a kill, so it closes where it last
    /// showed.
    public init(restoring stored: [Episode]) {
        list = stored.map { var e = $0; e.open = false; return e }
            .sorted { ($0.start, $0.rule) < ($1.start, $1.rule) }
    }

    /// Takes the Verdict shown at `at`, Unix seconds.
    public mutating func observe(at: Int, shown: [Finding], link: String? = nil) {
        // Resuming, Checking and All clear are not faults; Episodes opened in one run go in id order.
        let shown = shown.compactMap { f in f.rule.map { ($0, f) } }
            .filter { $0.0 != .resuming && $0.0 != .checking }
            .sorted { $0.0 < $1.0 }
        for i in list.indices where list[i].open && !shown.contains(where: { $0.0 == list[i].rule }) {
            list[i].open = false
        }
        for (rule, f) in shown {
            if let i = list.firstIndex(where: { $0.open && $0.rule == rule }) {
                list[i].end = at
                // Severity sorts most severe first.
                if f.severity < list[i].severity {
                    list[i].severity = f.severity
                    list[i].headline = f.headline
                }
            } else {
                list.append(Episode(rule: rule, domain: f.domain, severity: f.severity, headline: f.headline,
                                    start: at, end: at, open: true, link: link))
            }
        }
    }

    /// A Pause ends every open Episode.
    public mutating func pause() {
        for i in list.indices { list[i].open = false }
    }

    /// Drops closed Episodes that ended at or before `oldest`: History's A3 keeps
    /// `rows × 86 400` seconds.
    public mutating func retain(after oldest: Int) {
        list.removeAll { !$0.open && $0.end <= oldest }
    }

    /// Newest `start` first, as a list shows them.
    public func newest(_ n: Int) -> [Episode] { Array(list.reversed().prefix(n)) }
}
