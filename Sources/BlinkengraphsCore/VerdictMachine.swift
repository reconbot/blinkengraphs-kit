// spec rules/verdict-state.md

/// The one state the Verdict is in. Only `judged` can say "All clear".
public enum VerdictState: Equatable, Sendable {
    /// Diagnostics is off: there is no Verdict.
    case off
    /// In a Pause, its settle time included; also before measuring starts.
    case paused
    /// No usable network path, or the adapter `via` names is absent, as the headline says.
    case offline(String)
    /// The path is up and nothing can be judged yet.
    case checking
    /// The rules decide.
    case judged

    /// Whether the Verdict says something about the network or its absence. `paused` and
    /// `checking` don't, so they take no severity color.
    public var isVerdict: Bool {
        switch self {
        case .off, .paused, .checking: false
        case .offline, .judged: true
        }
    }

    /// The state's own Finding, shown above the rules'.
    var finding: Finding? {
        switch self {
        case .off, .judged: nil
        case .paused: Finding(rule: .resuming, domain: .paused, severity: .ok, headline: "Resuming measurements")
        case .offline(let headline): Finding(rule: .offline, domain: .offline, severity: .crit, headline: headline)
        case .checking: Finding(rule: .checking, domain: .checking, severity: .ok, headline: "Checking the network")
        }
    }
}

/// Moves the Verdict between its states and runs Settling inside them.
public struct VerdictMachine: Sendable {
    /// What one run of the rules saw.
    public struct Input: Sendable {
        public var diagnosticsOn: Bool
        public var paused: Bool
        /// The Offline headline, when there is no path or no `via` adapter.
        public var offline: String?
        public var link: Link
        /// A Gateway or Internet member has a result from this Link since the last Pause ended,
        /// the Link changed or the path came back; or the OS reports a captive network; or none
        /// of them is on.
        public var evidence: Bool
        public var firing: [Finding]

        public init(diagnosticsOn: Bool = true, paused: Bool = false, offline: String? = nil, link: Link,
                    evidence: Bool, firing: [Finding]) {
            self.diagnosticsOn = diagnosticsOn; self.paused = paused; self.offline = offline
            self.link = link; self.evidence = evidence; self.firing = firing
        }
    }

    public private(set) var state = VerdictState.paused
    private var link: Link?
    private var settler = Settler()

    public init() {}

    /// Runs the machine once at `at`, seconds on a clock that only moves forward. Returns the
    /// Verdict shown: empty in `off`, never otherwise.
    public mutating func run(at: Double, _ input: Input, timing: SettlingTiming) -> [Finding] {
        enter(input)
        switch state {
        case .off, .paused:
            return state.finding.map { [$0] } ?? []
        case .offline:
            return shown(settler.settle(at: at, findings: input.firing.filter(\.isLocal), timing: timing))
        case .checking, .judged:
            let firing = input.evidence ? input.firing : input.firing.filter(\.isLocal)
            let settled = settler.settle(at: at, findings: firing, timing: timing)
            let pending = firing.contains { !$0.isLocal && $0.rule != nil } && settled.allSatisfy(\.isLocal)
            if input.evidence, !pending { state = .judged }
            return shown(settled)
        }
    }

    /// The transitions that don't wait for the rules.
    private mutating func enter(_ input: Input) {
        defer { link = input.link }
        if !input.diagnosticsOn {
            state = .off
            settler.reset()
        } else if input.paused {
            state = .paused
            settler.reset()
        } else if let headline = input.offline {
            state = .offline(headline)
            settler.resetNetwork()
        } else {
            switch state {
            case .off, .paused, .offline:
                state = .checking
            case .checking, .judged:
                guard input.link != link || (state == .judged && !input.evidence) else { return }
                state = .checking
                settler.resetNetwork()
            }
        }
    }

    /// `settled` under the state's own Finding, which comes first among equals and replaces All clear.
    private func shown(_ settled: [Finding]) -> [Finding] {
        guard let own = state.finding else { return settled }
        return ([own] + settled.filter { $0.rule != nil }).enumerated()
            .sorted { ($0.element.severity, $0.offset) < ($1.element.severity, $1.offset) }
            .map(\.element)
    }
}

extension Finding {
    /// About the machine, not the network. All clear counts as local: it names no network fault.
    fileprivate var isLocal: Bool { rule.map(\.isLocal) ?? true }
}
