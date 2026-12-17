import XCTest
@testable import iGuitar

final class GPReaderTests: XCTestCase {
    private func fixtureData(_ name: String, _ ext: String) throws -> Data {
        let bundle = Bundle(for: type(of: self))
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: ext),
                               "Missing fixture \(name).\(ext)")
        return try Data(contentsOf: url)
    }

    func testGP5() throws { try assertCommonSong(try fixtureData("sample", "gp5")) }
    func testGP4() throws { try assertCommonSong(try fixtureData("sample", "gp4")) }
    func testGP3() throws { try assertCommonSong(try fixtureData("sample", "gp3")) }

    private func assertCommonSong(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        let song = try GPReader.read(data: data)
        XCTAssertEqual(song.name, "Fixture Song", file: file, line: line)
        XCTAssertEqual(song.artist, "iGuitar Tests", file: file, line: line)
        XCTAssertEqual(song.measureHeaders.count, 2, file: file, line: line)
        XCTAssertEqual(song.tracks.count, 1, file: file, line: line)

        let track = try XCTUnwrap(song.tracks.first)
        XCTAssertEqual(track.name, "Test Guitar", file: file, line: line)
        XCTAssertEqual(track.tuning, [64, 59, 55, 50, 45, 40], file: file, line: line)
        XCTAssertEqual(track.measures.count, 2, file: file, line: line)
        XCTAssertEqual(track.measures[1].startTick, 3840, file: file, line: line)

        let firstBeat = try XCTUnwrap(track.measures[0].beats.first)
        XCTAssertEqual(firstBeat.start, 0, file: file, line: line)
        let firstNote = try XCTUnwrap(firstBeat.voices.first?.notes.first)
        XCTAssertEqual(firstNote.string, 6, file: file, line: line)
        XCTAssertEqual(firstNote.fret, 3, file: file, line: line)
        XCTAssertEqual(track.measures[0].beats.count, 4, file: file, line: line)
    }

    func testGPX() throws {
        let song = try GPXReader.read(data: try fixtureData("sample", "gpx"))
        XCTAssertEqual(song.name, "Fixture GPX")
        XCTAssertEqual(song.artist, "iGuitar Tests")
        XCTAssertEqual(song.measureHeaders.count, 2)
        XCTAssertEqual(song.measureHeaders[1].repeatOpen, true)
        XCTAssertEqual(song.measureHeaders[1].repeatClose, 2)

        let track = try XCTUnwrap(song.tracks.first)
        XCTAssertEqual(track.name, "GPX Guitar")
        XCTAssertEqual(track.tuning, [64, 59, 55, 50, 45, 40])
        XCTAssertEqual(track.measures[1].startTick, 3840)

        let firstNote = try XCTUnwrap(track.measures[0].beats.first?.voices.first?.notes.first)
        XCTAssertEqual(firstNote.string, 6)
        XCTAssertEqual(firstNote.fret, 3)
        XCTAssertEqual(firstNote.velocity, 100)

        let secondMeasureBeat = try XCTUnwrap(track.measures[1].beats.first)
        XCTAssertEqual(secondMeasureBeat.voices.first?.duration.value, 2)
        XCTAssertEqual(secondMeasureBeat.voices.first?.notes.first?.string, 1)
        XCTAssertEqual(secondMeasureBeat.voices.first?.notes.first?.fret, 12)
    }

    func testImporterDispatchesByExtension() throws {
        let song = try SongImporter.read(data: try fixtureData("sample", "gp5"), fileExtension: "gp5")
        XCTAssertEqual(song.name, "Fixture Song")
    }
}
