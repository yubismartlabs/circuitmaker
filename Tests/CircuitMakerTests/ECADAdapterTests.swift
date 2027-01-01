import XCTest
import ECADCore
@testable import CircuitMaker

final class ECADAdapterTests: XCTestCase {
    func testKiCadDefinitionMapsToIndependentECADComponent() throws {
        let symbol = """
        (kicad_symbol_lib (version 20231120) (generator test)
          (symbol "Sensor"
            (symbol "Sensor_1_1"
              (rectangle (start -2 2) (end 2 -2))
              (pin input line (at -4 0 0) (length 2) (name "IN") (number "1"))
              (pin power_in line (at 4 0 180) (length 2) (name "VCC") (number "2")))))
        """
        let footprint = """
        (footprint "Sensor"
          (fp_rect (start -2 -2) (end 2 2) (layer "F.CrtYd") (stroke (width 0.05)))
          (fp_line (start -2 -2) (end 2 -2) (layer "F.SilkS") (stroke (width 0.12)))
          (pad "1" smd rect (at -1 0) (size 1 1))
          (pad "2" smd roundrect (at 1 0) (size 1 1)))
        """
        let defs = try KiCadImporter.parse(["Sensor.kicad_sym": Data(symbol.utf8),
                                             "Sensor.kicad_mod": Data(footprint.utf8)], source: "test")
        let component = try ECADComponentAdapter.component(from: XCTUnwrap(defs.first), designator: "U1")
        XCTAssertEqual(component.symbol.pins.map(\.electricalType), [.input, .power])
        XCTAssertEqual(component.footprint.pads.map(\.shape), [.rect, .roundrect])
        XCTAssertNotNil(component.footprint.courtyard)
        XCTAssertEqual(component.footprint.silkscreen.count, 1)
        var doc = ECADDocument()
        doc.components = [component]
        XCTAssertNoThrow(try ECADResolver.resolve(doc))
    }
}
