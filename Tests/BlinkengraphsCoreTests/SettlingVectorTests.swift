import Testing
import BlinkengraphsCore

struct SettlingVector: Decodable {
    struct Step: Decodable {
        let at: Double
        let firing: [Finding]
        let expected: [Finding]
        let afterPause: Bool?
        enum CodingKeys: String, CodingKey { case at, firing, expected, afterPause = "after_pause" }
    }
    let sustainS: Double
    let holdS: Double
    let steps: [Step]
    enum CodingKeys: String, CodingKey { case sustainS = "sustain_s", holdS = "hold_s", steps }
}

@Test func settlingVectors() throws {
    for (name, v) in try Spec.vectors("verdict-settling", as: SettlingVector.self) {
        var settler = Settler()
        let timing = SettlingTiming(sustainS: v.sustainS, holdS: v.holdS)
        for step in v.steps {
            if step.afterPause == true { settler.reset() }
            let shown = settler.settle(at: step.at, findings: step.firing, timing: timing)
            #expect(shown.map(\.unruled) == step.expected, "\(name) at \(step.at)")
        }
    }
}

struct EpisodeVector: Decodable {
    struct Step: Decodable {
        let at: Int
        let verdict: [Finding]
        let afterPause: Bool?
        enum CodingKeys: String, CodingKey { case at, verdict, afterPause = "after_pause" }
    }
    let steps: [Step]
    let expected: [Episode]
}

@Test func episodeVectors() throws {
    for (name, v) in try Spec.vectors("episodes", as: EpisodeVector.self) {
        var episodes = Episodes()
        for step in v.steps {
            if step.afterPause == true { episodes.pause() }
            episodes.observe(at: step.at, shown: step.verdict)
        }
        #expect(episodes.list == v.expected, "\(name)")
    }
}

@Test func anEpisodeOpenAtAKillClosesOnRestore() {
    let open = Episode(rule: .dns, domain: .dns, severity: .warn, headline: "x", start: 5, end: 9, open: true)
    #expect(Episodes(restoring: [open]).list.map(\.open) == [false])
}

@Test func retainKeepsOpenEpisodesAndThoseEndingAfterTheCutoff() {
    var e = Episodes()
    e.observe(at: 10, shown: [Finding(rule: .dns, domain: .dns, severity: .warn, headline: "a")])
    e.observe(at: 20, shown: [Finding(rule: .paging, domain: .localLoad, severity: .warn, headline: "b")])
    e.retain(after: 15)
    #expect(e.list.map(\.rule) == [.paging])
}

@Test func defaultsCarryTheSettlingTiming() throws {
    let d = try Defaults.decode(Spec.file("defaults.json"))
    #expect(d.verdict == SettlingTiming(sustainS: 5, holdS: 15))
}
