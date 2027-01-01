import XCTest
@testable import ECADCore

final class ECADAnnotationTests: XCTestCase {
    private func part(_ designator: String) -> ECADComponent {
        ECADComponent(
            designator: designator, value: "1k",
            symbol: .init(pins: [.init(pinNumber: "1", pinName: "P", electricalType: .passive,
                                       position: .init(x: 0, y: 0))]),
            footprint: .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                                          size: .init(width: 1, height: 1))])
        )
    }

    private let square = [ECADPoint(x: 12, y: 8), ECADPoint(x: 16, y: 8),
                          ECADPoint(x: 16, y: 12), ECADPoint(x: 12, y: 12)]

    private func routedDocument() -> (ECADDocument, ECADComponent) {
        var d = ECADDocument()
        let a = part("R1")
        d.components = [a]
        d.placements = [a.id: .init(position: .init(x: 10, y: 10))]
        d.traces = [.init(anchor: .init(a.id, "1"), layer: .topCopper, width: 0.4,
                          points: [.init(x: 10, y: 10), .init(x: 18, y: 10)])]
        return (d, a)
    }

    func testKeepoutFlagsCopperOnSameLayerOnly() throws {
        var (d, _) = routedDocument()
        d.keepouts = [.init(layer: .topCopper, boundary: square)]
        let top = ECADBoardChecks.check(try ECADResolver.resolve(d)).filter { $0.kind == .keepout }
        XCTAssertEqual(top.count, 1, "\(top)")
        XCTAssertEqual(top[0].layer, .topCopper)
        XCTAssertTrue(top[0].message.lowercased().contains("keepout"), top[0].message)
        XCTAssertEqual(top[0].severity, .error)

        // The same polygon on another copper layer does not affect top copper.
        d.keepouts = [.init(layer: .bottomCopper, boundary: square)]
        XCTAssertTrue(ECADBoardChecks.check(try ECADResolver.resolve(d)).filter { $0.kind == .keepout }.isEmpty)

        // A keepout away from every copper shape is clean.
        d.keepouts = [.init(layer: .topCopper,
                            boundary: [.init(x: 30, y: 30), .init(x: 34, y: 30),
                                       .init(x: 34, y: 34), .init(x: 30, y: 34)])]
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(d)).contains { $0.kind == .keepout })
    }

    func testKeepoutAndDimensionValidation() throws {
        var d = ECADDocument()
        d.keepouts = [.init(layer: .topCopper, boundary: square)]
        d.dimensions = [.init(start: .init(x: 0, y: 0), end: .init(x: 3, y: 4))]
        XCTAssertNoThrow(try ECADResolver.resolve(d))
        XCTAssertEqual(d.dimensions[0].length, 5, accuracy: 1e-9)

        var invalid = d
        invalid.keepouts = [.init(layer: .topSilkscreen, boundary: square)]
        XCTAssertThrowsError(try ECADResolver.resolve(invalid)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Keepout"), error.localizedDescription)
        }

        invalid = d
        invalid.keepouts = [.init(layer: .topCopper, boundary: [.init(x: 0, y: 0), .init(x: 1, y: 1)])]
        XCTAssertThrowsError(try ECADResolver.resolve(invalid)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Keepout"), error.localizedDescription)
        }

        invalid = d
        invalid.dimensions = [.init(start: .init(x: 1, y: 1), end: .init(x: 1, y: 1))]
        XCTAssertThrowsError(try ECADResolver.resolve(invalid)) { error in
            XCTAssertTrue(error.localizedDescription.contains("dimension"), error.localizedDescription)
        }

        invalid = d
        invalid.dimensions = [.init(start: .init(x: .nan, y: 0), end: .init(x: 1, y: 0))]
        XCTAssertThrowsError(try ECADResolver.resolve(invalid)) { error in
            XCTAssertTrue(error.localizedDescription.contains("dimension"), error.localizedDescription)
        }
    }

    func testTextNotesValidateAndAnnotationsRoundTrip() throws {
        var d = ECADDocument()
        d.textNotes = [.init(text: "Power supply", position: .init(x: 5, y: 5))]
        d.keepouts = [.init(layer: .topCopper, boundary: square)]
        d.dimensions = [.init(start: .init(x: 0, y: 0), end: .init(x: 0, y: 2.54))]
        XCTAssertNoThrow(try ECADResolver.resolve(d))

        var invalid = d
        invalid.textNotes = [.init(text: "   ", position: .init(x: 5, y: 5))]
        XCTAssertThrowsError(try ECADResolver.resolve(invalid)) { error in
            XCTAssertTrue(error.localizedDescription.contains("text note"), error.localizedDescription)
        }

        invalid = d
        invalid.textNotes = [.init(text: "Note", position: .init(x: 5, y: 5), sheetID: UUID())]
        XCTAssertThrowsError(try ECADResolver.resolve(invalid)) { error in
            XCTAssertTrue(error.localizedDescription.contains("text note"), error.localizedDescription)
        }

        invalid = d
        invalid.textNotes = [.init(text: "Note", position: .init(x: .infinity, y: 0))]
        XCTAssertThrowsError(try ECADResolver.resolve(invalid)) { error in
            XCTAssertTrue(error.localizedDescription.contains("text note"), error.localizedDescription)
        }

        invalid = d
        invalid.textNotes = [.init(text: String(repeating: "x", count: 2001), position: .init(x: 0, y: 0))]
        XCTAssertThrowsError(try ECADResolver.resolve(invalid))

        // Full round-trip preserves every annotation.
        let encoded = try JSONEncoder().encode(d)
        XCTAssertEqual(try JSONDecoder().decode(ECADDocument.self, from: encoded), d)

        // Older documents without the new keys decode to empty arrays.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["textNotes", "keepouts", "dimensions"] { object.removeValue(forKey: key) }
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let legacy = try JSONDecoder().decode(ECADDocument.self, from: legacyData)
        XCTAssertTrue(legacy.textNotes.isEmpty)
        XCTAssertTrue(legacy.keepouts.isEmpty)
        XCTAssertTrue(legacy.dimensions.isEmpty)
        XCTAssertEqual(legacy.components, d.components)
        XCTAssertEqual(legacy.board, d.board)
    }
}
