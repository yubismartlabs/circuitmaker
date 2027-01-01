import XCTest
import ECADCore
import ECADManufacturing

final class ECADManufacturingTests: XCTestCase {
    private func part(_ ref: String) -> ECADComponent {
        .init(designator: ref,value: "10k",mpn: "RC10K",symbol: .init(pins: [
            .init(pinNumber: "1",pinName: "1",electricalType: .passive,position: .init(x: 0,y: 0))]),
              footprint: .init(pads: [.init(padNumber: "1",position: .init(x: 0,y: 0),
                                           size: .init(width: 2,height: 2),shape: .circle,drillDiameter: 0.8)],
                               holes: [.init(position: .init(x: 3,y: 0),diameter: 1.2),
                                       .init(position: .init(x: 4,y: 0),diameter: 1,drillOnBoard: false)]),
              supplyInfo: [.init(manufacturer: "Example",mpn: "RC10K",distributor: "Supplier",distributorSKU: "123",
                                 unitPrice: Decimal(string: "0.25"),currency: "USD",stockCount: 50,lifecycleStatus: .active)])
    }
    func testBOMGroupsAndPreservesCurrency() throws {
        var d = ECADDocument(); d.components = [part("R1"),part("R2")]
        let rows = ECADManufacturing.bom(d)
        XCTAssertEqual(rows.count,1); XCTAssertEqual(rows[0].quantity,2)
        XCTAssertEqual(rows[0].extendedPrice,Decimal(string: "0.50"))
        XCTAssertEqual(rows[0].currency,"USD")
        let files = try ECADManufacturing.bomFiles(d)
        XCTAssertTrue(String(decoding: try XCTUnwrap(files["BOM.csv"]),as: UTF8.self).contains("R1 R2"))
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: XCTUnwrap(files["BOM.json"])))
    }
    func testFabricationLayersAndDrills() throws {
        var d = ECADDocument(); let c = part("R1"); d.components = [c]
        d.placements[c.id] = .init(position: .init(x: 10,y: 12))
        d.board.copperLayers = [.topCopper,.innerCopper1,.innerCopper2,.bottomCopper]
        d.vias = [.init(anchor: .init(c.id,"1"),position: .init(x: 20,y: 12))]
        let files = try ECADManufacturing.fabricationFiles(ECADResolver.resolve(d))
        for i in 1...4 {
            let g = String(decoding: try XCTUnwrap(files["Copper-L\(i).gbr"]),as: UTF8.self)
            XCTAssertTrue(g.contains("%FSLAX46Y46*%")); XCTAssertTrue(g.contains("G36*")); XCTAssertTrue(g.hasSuffix("M02*\n"))
        }
        let plated = String(decoding: try XCTUnwrap(files["Plated.drl"]),as: UTF8.self)
        let nonplated = String(decoding: try XCTUnwrap(files["Nonplated.drl"]),as: UTF8.self)
        XCTAssertTrue(plated.contains("X10.000000Y-12.000000")); XCTAssertTrue(plated.contains("X20.000000Y-12.000000"))
        XCTAssertTrue(nonplated.contains("X13.000000Y-12.000000")); XCTAssertFalse(nonplated.contains("X14.000000"))
        XCTAssertNotNil(files["Outline.gbr"]); XCTAssertNotNil(files["Placement.csv"])
    }
    func testExportRejectsOutOfRangeCoordinates() throws {
        var d = ECADDocument()
        d.board.outline = [.init(x: 0,y: 0),.init(x: 11000,y: 0),.init(x: 11000,y: 10),.init(x: 0,y: 10)]
        let snap = try ECADResolver.resolve(d)
        XCTAssertThrowsError(try ECADManufacturing.fabricationFiles(snap))
    }
}
