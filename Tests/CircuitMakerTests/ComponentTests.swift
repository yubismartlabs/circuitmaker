import XCTest
@testable import CircuitMaker

final class ComponentTests: XCTestCase {
    func testKiCadInheritanceAndFootprint() throws {
        let symbols = """
        (kicad_symbol_lib
          (symbol "Base" (property "Footprint" "Package:SO")
            (symbol "Base_1_1"
              (rectangle (start -2 2) (end 2 -2))
              (pin input line (at -4 0 0) (length 2)
                (name "IN") (number "1"))
              (pin output line (at 4 0 180) (length 2)
                (name "OUT") (number "2"))))
          (symbol "Child" (extends "Base")))
        """
        let footprint = """
        (footprint "SO"
          (fp_rect (start -2 -2) (end 2 2) (stroke (width 0.12)) (layer "F.SilkS"))
          (fp_circle (center 0 0) (end 0.3 0) (stroke (width 0.05)) (layer "F.Fab"))
          (pad "1" smd rect (at -1 0) (size 1 2))
                        (pad "2" smd rect (at 1 0) (size 1 2)))
        """
        let defs = try KiCadImporter.parse(["a.kicad_sym": Data(symbols.utf8),
                                             "SO.kicad_mod": Data(footprint.utf8)], source: "test")
        XCTAssertEqual(defs.count, 2)
        let base = try XCTUnwrap(defs.first { $0.name == "Base" })
        let child = try XCTUnwrap(defs.first { $0.name == "Child" })
        XCTAssertEqual(base.pins.map(\.number), ["1", "2"])
        XCTAssertEqual(child.pins.count, 2)
        XCTAssertEqual(base.pads.count, 2)
        XCTAssertEqual(base.footprintGraphics?.map(\.layer), ["F.SilkS", "F.Fab"])
        XCTAssertEqual(base.graphics.first?.type, "rect")
        try base.validate()
    }
    func testDeflatedZipAndInvalidArchive() throws {
        let zip = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAIAO5MnF3gf/n8HAAAAB8AAAAOAAAAdGVzdC5raWNhZF9zeW3TyM5MTkyJL67MTcrPic/JTFLQgLAVlByVNDUBUEsBAhQDFAAAAAgA7kycXeB/+fwcAAAAHwAAAA4AAAAAAAAAAAAAAIABAAAAAHRlc3Qua2ljYWRfc3ltUEsFBgAAAAABAAEAPAAAAEgAAAAAAA=="))
        let files = try ComponentZIP.files(zip)
        XCTAssertEqual(String(data: try XCTUnwrap(files["test.kicad_sym"]), encoding: .utf8), "(kicad_symbol_lib (symbol \"A\"))")
        XCTAssertThrowsError(try ComponentZIP.files(Data([1, 2, 3])))
    }
    func testImmutableLibraryAndProjectReference() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ComponentLibrary(root: root)
        let text = "(footprint \"P\" (pad \"1\" smd rect (at 0 0) (size 1 1)))"
        var def = try XCTUnwrap(KiCadImporter.parse(["P.kicad_mod": Data(text.utf8)], source: "P").first)
        try library.publish(def)
        let ref = def.reference
        var part = Part(.custom, x: 10, y: 20)
        part.component = ref; part.definition = def
        let data = try JSONEncoder().encode(Circuit(parts: [part], wires: []))
        let decoded = try JSONDecoder().decode(Circuit.self, from: data)
        XCTAssertEqual(decoded.parts.first?.component, ref)
        XCTAssertNil(decoded.parts.first?.definition)
        XCTAssertNotNil(library.resolve(ref))
        def.name = "Changed"
        XCTAssertThrowsError(try library.publish(def))
        def.version = "1.0.1"
        try library.publish(def)
        XCTAssertEqual(library.definitions.count, 2)
    }
    func testSpiceRejectsExternalCommands() throws {
        let good = SpiceBinding(source: ".subckt R a b\nR1 a b 1k\n.ends R",
                                subcircuit: "R", terminals: ["a": "1", "b": "2"])
        try SpiceWorker.validate(good, pins: ["1", "2"])
        var bad = good
        bad.source = ".subckt R a b\n.include /tmp/model\n.ends R"
        XCTAssertThrowsError(try SpiceWorker.validate(bad, pins: ["1", "2"]))
        bad.source = ".subckt R a b\n.control\nshell ls\n.endc\n.ends R"
        XCTAssertThrowsError(try SpiceWorker.validate(bad, pins: ["1", "2"]))
    }
}
