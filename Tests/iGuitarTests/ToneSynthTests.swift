import XCTest
@testable import iGuitar

final class ToneSynthTests: XCTestCase {
    func testPluckIsBoundedAndDecays() {
        let samples = ToneSynth.pluck(midi: 64, sampleRate: 44_100)
        XCTAssertFalse(samples.isEmpty)
        let peak = samples.map { abs($0) }.max() ?? 0
        XCTAssertGreaterThan(peak, 0.01)
        XCTAssertLessThanOrEqual(peak, 1.0)
        XCTAssertTrue(samples.allSatisfy { $0.isFinite })
        // The tail is faded out so buffers do not click.
        let tail = samples.suffix(100).map { abs($0) }.max() ?? 1
        XCTAssertLessThan(tail, 0.05)
    }

    func testDrumIsBounded() {
        for key in [35, 38, 42, 49] {
            let samples = ToneSynth.drum(key: key, sampleRate: 44_100)
            XCTAssertFalse(samples.isEmpty)
            let peak = samples.map { abs($0) }.max() ?? 0
            XCTAssertGreaterThan(peak, 0.01)
            XCTAssertLessThanOrEqual(peak, 1.0)
        }
    }

    func testOutOfRangePitchIsEmpty() {
        XCTAssertTrue(ToneSynth.pluck(midi: -1, sampleRate: 44_100).isEmpty)
        XCTAssertTrue(ToneSynth.pluck(midi: 200, sampleRate: 44_100).isEmpty)
    }
}
