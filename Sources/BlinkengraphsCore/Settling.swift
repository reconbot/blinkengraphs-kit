// spec rules/verdict.md, "Settling"
import Foundation

/// `defaults.json` `verdict`: how long a rule fires before its Finding shows, and how long it
/// stays after the rule stops.
public struct SettlingTiming: Codable, Equatable, Sendable {
    public var sustainS: Double
    public var holdS: Double
    public init(sustainS: Double, holdS: Double) { self.sustainS = sustainS; self.holdS = holdS }
    enum CodingKeys: String, CodingKey { case sustainS = "sustain_s", holdS = "hold_s" }
}

/// Turns each run of the rules into the Verdict shown, so a blip doesn't change it.
public struct Settler: Sendable {
    private struct Track: Sendable {
        /// When its unbroken run of firings began; nil once a run of the rules left it out.
        var start: Double?
        /// When it last fired, and what it gave then.
        var last: Double
        var finding: Finding
        var shown: Bool
    }

    private var tracks: [Rule: Track] = [:]

    public init() {}

    /// Ends every run and drops every held Finding: after a Pause, or with Diagnostics off.
    public mutating func reset() { tracks = [:] }

    /// The same for the network and DNS rules alone: the network they judged is gone.
    public mutating func resetNetwork() { tracks = tracks.filter { $0.key.isLocal } }

    /// The Verdict shown at `at`, seconds on a clock that only moves forward, for the rules'
    /// `findings` then.
    public mutating func settle(at: Double, findings: [Finding], timing: SettlingTiming) -> [Finding] {
        var firing: [Rule: Finding] = [:]
        for f in findings { if let r = f.rule { firing[r] = f } }
        for rule in tracks.keys where firing[rule] == nil { tracks[rule]?.start = nil }
        for (rule, f) in firing {
            var t = tracks[rule] ?? Track(start: nil, last: at, finding: f, shown: false)
            let start = t.start ?? at
            t.start = start
            t.last = at
            t.finding = f
            // A sign-in page is a state of the network, not a rate one lost Round can push past a
            // threshold, so it doesn't wait.
            t.shown = t.shown || rule == .captivePortal || at - start >= timing.sustainS
            tracks[rule] = t
        }
        tracks = tracks.filter { rule, t in firing[rule] != nil || (t.shown && at - t.last < timing.holdS) }
        // A held blocker yields once a rule it stops fires: that network is back.
        tracks = tracks.filter { rule, _ in firing[rule] != nil || !rule.stops.contains { firing[$0] != nil } }
        // A blocker showing and firing drops what the rules it stops still hold.
        for (rule, t) in tracks where t.shown && firing[rule] != nil {
            tracks = tracks.filter { r, _ in firing[r] != nil || !rule.stops.contains(r) }
        }
        let shown = tracks.filter(\.value.shown).sorted { $0.key < $1.key }.map(\.value.finding)
        guard !shown.isEmpty else { return [.allClear] }
        // Stable: ties keep the id table's order.
        return shown.enumerated()
            .sorted { ($0.element.severity, $0.offset) < ($1.element.severity, $1.offset) }
            .map(\.element)
    }
}

extension Rule {
    /// Whether it judges this machine rather than the network (spec rules/verdict.md, "Local rules").
    var isLocal: Bool { self >= .cpuPinned }

    /// The rules this one, showing, keeps from running.
    var stops: [Rule] {
        let network: [Rule] = [.ipv6Broken, .ipv4Broken, .internetUnreachable, .icmpFiltered, .ispLoss,
                               .remoteLoss, .uploadSaturated, .dns]
        switch self {
        case .gatewayUnreachable: return [.lanUnstable, .captivePortal] + network
        case .captivePortal: return network
        default: return []
        }
    }
}
