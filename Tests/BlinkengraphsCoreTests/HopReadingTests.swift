import BlinkengraphsCore
import Testing

private func row(_ ttl: Int, _ rtts: [Double?]) -> HopRow {
    HopRow(ttl: ttl, addr: "192.0.2.1", sent: rtts.count, loss: 0, lastMs: nil, bestMs: nil, avgMs: nil, p95Ms: nil,
           worstMs: nil, rtts: rtts)
}

/// Eleven sweeps across 100 points: one every 10, the newest at the right edge.
@Test func aPointerReadsTheNearestSweepCountedFromTheNewest() {
    let full = row(3, Array(repeating: 1, count: 11))
    #expect(HopReading(full, at: 100, width: 100, window: 11) == HopReading(ttl: 3, age: 0))
    #expect(HopReading(full, at: 86, width: 100, window: 11)?.age == 1)
    #expect(HopReading(full, at: 0, width: 100, window: 11)?.age == 10)
    #expect(HopReading(full, at: 120, width: 100, window: 11)?.age == 0, "past the right edge")
}

@Test func thereIsNothingToReadLeftOfTheOldestSweepOrBeforeLayout() {
    let short = row(3, [1, 2])
    #expect(HopReading(short, at: 90, width: 100, window: 11)?.age == 1)
    #expect(HopReading(short, at: 80, width: 100, window: 11) == nil)
    #expect(HopReading(short, at: 0, width: 0, window: 11) == nil)
}

@Test func aReadingGivesEveryRowsRTTInThatSweep() {
    let reading = HopReading(ttl: 1, age: 1)
    #expect(reading.rtt(in: row(1, [5, 6, 7])) == 6)
    #expect(reading.rtt(in: row(2, [5, nil, 7])) == nil)
    #expect(reading.rtt(in: row(3, [7])) == nil)
}

@Test func aReadingSaysHowLongAgo() {
    #expect([0, 1, 12].map { HopReading(ttl: 1, age: $0).when } == ["Latest round", "1 round ago", "12 rounds ago"])
}
