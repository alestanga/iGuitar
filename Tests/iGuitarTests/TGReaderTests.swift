import XCTest
@testable import iGuitar

final class TGReaderTests: XCTestCase {
    private func fixture(_ name: String, _ ext: String) throws -> Data {
        let bundle = Bundle(for: type(of: self))
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: ext),
                               "Missing fixture \(name).\(ext)")
        return try Data(contentsOf: url)
    }

    func testArchiveContainsExpectedEntries() throws {
        let zip = try ZipArchive(data: try fixture("tuxguitar_sample", "tg"))
        let version = try XCTUnwrap(zip.data(for: "version.txt"))
        XCTAssertTrue(String(decoding: version, as: UTF8.self).contains("2.0"))
        XCTAssertNotNil(zip.data(for: "content.xml"))
    }

    func testSampleSongStructure() throws {
        let song = try TGReader.read(data: try fixture("tuxguitar_sample", "tg"))

        XCTAssertEqual(song.name, "Guitar tuner")
        XCTAssertEqual(song.artist, "www.tuxguitar.com.ar")
        XCTAssertEqual(song.measureHeaders.count, 18)
        XCTAssertEqual(song.tracks.count, 1)
        XCTAssertEqual(song.channels.count, 2)

        let track = try XCTUnwrap(song.tracks.first)
        XCTAssertEqual(track.name, "Guitar (standard tuning)")
        XCTAssertEqual(track.tuning, [64, 59, 55, 50, 45, 40])
        XCTAssertEqual(track.measures.count, 18)
        XCTAssertFalse(track.isPercussion)
        XCTAssertEqual(track.lyric?.from, 1)
    }

    func testMeasureAndBeatPositions() throws {
        let song = try TGReader.read(data: try fixture("tuxguitar_sample", "tg"))
        let track = try XCTUnwrap(song.tracks.first)

        // 4/4 at PPQ 960: every measure is 3840 ticks long.
        XCTAssertEqual(track.measures[0].startTick, 0)
        XCTAssertEqual(track.measures[1].startTick, 3840)

        // First measure: one whole-note beat on the low E string.
        let firstBeat = try XCTUnwrap(track.measures[0].beats.first)
        XCTAssertEqual(firstBeat.start, 0)
        let firstNote = try XCTUnwrap(firstBeat.voices.first?.notes.first)
        XCTAssertEqual(firstNote.string, 6)
        XCTAssertEqual(firstNote.fret, 0)

        // Eighth measure: four quarter notes.
        let eighthMeasure = track.measures[7]
        XCTAssertEqual(eighthMeasure.beats.map(\.start), [0, 960, 1920, 2880])
        XCTAssertEqual(eighthMeasure.beats.first?.voices.first?.duration.value, 4)
    }

    func testDottedAndTupletDurations() {
        XCTAssertEqual(Duration(value: 4).ticks, 960)
        XCTAssertEqual(Duration(value: 8).ticks, 480)
        XCTAssertEqual(Duration(value: 4, dots: 1, tuplet: nil).ticks, 1440)
        let tripletEighth = Duration(value: 8, dots: 0, tuplet: Tuplet(enters: 3, times: 2))
        XCTAssertEqual(tripletEighth.ticks, 320)
    }

    func testTimelineTempoMap() {
        var song = Song()
        song.measureHeaders = [MeasureHeader(id: 1), MeasureHeader(id: 2)]
        let timeline = SongTimeline(song: song)

        XCTAssertEqual(timeline.totalTicks, 7680)
        XCTAssertEqual(timeline.time(atTick: 0), 0, accuracy: 0.0001)
        // 120 BPM: one 4/4 measure is 2 seconds.
        XCTAssertEqual(timeline.time(atTick: 3840), 2.0, accuracy: 0.0001)
        XCTAssertEqual(timeline.tick(atTime: 2.0), 3840)
        XCTAssertEqual(timeline.measureIndex(atTick: 3841), 1)
    }
}
