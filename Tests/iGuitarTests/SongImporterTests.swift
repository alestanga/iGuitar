import XCTest
@testable import iGuitar

final class SongImporterSniffTests: XCTestCase {
    private func fixtureData(_ name: String, _ ext: String) throws -> Data {
        let bundle = Bundle(for: type(of: self))
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: ext),
                                "Missing fixture \(name).\(ext)")
        return try Data(contentsOf: url)
    }

    /// SongDocument receives file contents without a filename, so dispatch
    /// must work from sniffing alone for every supported format.
    func testSniffAcceptsAllFixtureFormats() throws {
        XCTAssertEqual(try SongImporter.read(data: try fixtureData("tuxguitar_sample", "tg"), fileExtension: "").name, "Guitar tuner")
        XCTAssertEqual(try SongImporter.read(data: try fixtureData("sample", "gp3"), fileExtension: "").name, "Fixture Song")
        XCTAssertEqual(try SongImporter.read(data: try fixtureData("sample", "gp4"), fileExtension: "").name, "Fixture Song")
        XCTAssertEqual(try SongImporter.read(data: try fixtureData("sample", "gp5"), fileExtension: "").name, "Fixture Song")
        XCTAssertEqual(try SongImporter.read(data: try fixtureData("sample", "gpx"), fileExtension: "").name, "Fixture GPX")
    }
}
