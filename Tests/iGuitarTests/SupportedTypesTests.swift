import XCTest
import UniformTypeIdentifiers
@testable import iGuitar

final class SupportedTypesTests: XCTestCase {
    /// The document picker and DocumentGroup rely on these explicit UTI
    /// identifiers (declared in Info.plist) resolving at runtime.
    func testContentTypesResolveDeclaredIdentifiers() {
        let identifiers = Set(SupportedTypes.contentTypes.map(\.identifier))
        XCTAssertTrue(identifiers.isSuperset(of: [
            "app.iguitar.tuxguitar",
            "app.iguitar.gp3",
            "app.iguitar.gp4",
            "app.iguitar.gp5",
            "app.iguitar.gpx",
        ]))
        // Catch-all so provider-reported files (Nextcloud) stay selectable.
        XCTAssertTrue(identifiers.contains("public.data"))
    }
}
