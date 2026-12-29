import Testing
@testable import RecordCallCore

@Test func emptyTrackIsSilent() {
    #expect(SilenceCheck.isSilent([]))
}

@Test func allZerosIsSilent() {
    #expect(SilenceCheck.isSilent([Float](repeating: 0, count: 48_000)))
}

@Test func oneLoudSampleIsNotSilent() {
    var samples = [Float](repeating: 0, count: 48_000)
    samples[20_000] = -0.5
    #expect(SilenceCheck.isSilent(samples) == false)
}

@Test func faintNoiseBelowThresholdIsSilent() {
    let samples = (0..<48_000).map { Float($0 % 2 == 0 ? 0.0005 : -0.0005) }
    #expect(SilenceCheck.isSilent(samples))
    #expect(SilenceCheck.isSilent(peak: 0.0005))
    #expect(SilenceCheck.isSilent(peak: 0.02) == false)
}
