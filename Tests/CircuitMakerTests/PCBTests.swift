import XCTest
@testable import CircuitMaker

final class PCBTests: XCTestCase {
    func testUnoModuleArtworkAndHeaderMapping() throws {
        let uno = try XCTUnwrap(UnoModule.footprint())
        XCTAssertEqual(uno.pads.count, 32)
        XCTAssertEqual(uno.holes?.count, 4)
        XCTAssertTrue(uno.holes?.allSatisfy { !$0.drillOnBoard } == true)
        XCTAssertTrue(uno.graphics?.contains { $0.layer == "F.SilkS" } == true)
        XCTAssertTrue(uno.graphics?.contains { $0.layer == "F.Fab" } == true)
        XCTAssertEqual(uno.pads.first { $0.label == "D13" }?.number, "D13")
        XCTAssertEqual(uno.pads.filter { $0.number == "GND" }.count, 3)
        XCTAssertEqual(uno.pads.filter { $0.number == "A4" }.count, 2)
        XCTAssertEqual(uno.pads.first { $0.label == "NC" }?.unconnected, true)
    }
    func testNetRoutingAndFabrication() throws {
        let a = Part(.resistor, x: 0, y: 0), b = Part(.resistor, x: 0, y: 0)
        let circuit = Circuit(parts: [a,b], wires: [Wire(from: a.endpoint("2"), to: b.endpoint("1"), color: "red")])
        var board = PCBLayout()
        board.synchronize(circuit)
        board.footprints[0].placed = true; board.footprints[0].x = 10; board.footprints[0].y = 10
        board.footprints[1].placed = true; board.footprints[1].x = 30; board.footprints[1].y = 10
        board.footprints[0].needsReview = false; board.footprints[1].needsReview = false
        XCTAssertTrue(PCBGeometry.check(board, circuit: circuit).contains { $0.contains("Unrouted") })
        let start = board.footprints[0].world(board.footprints[0].pads[1].position)
        let end = board.footprints[1].world(board.footprints[1].pads[0].position)
        board.traces.append(PCBTrace(terminal: a.endpoint("2"), layer: .top, width: 0.4, points: [start,end]))
        XCTAssertTrue(PCBGeometry.check(board, circuit: circuit).isEmpty)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        try PCBManufacturing.export(board, to: output)
        for name in ["Copper-Top.gbr","Copper-Bottom.gbr","Outline.gbr","Plated-drill.drl","Legend-Top.gbr"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: output.appendingPathComponent(name).path))
        }
        let copper = try String(contentsOf: output.appendingPathComponent("Copper-Top.gbr"), encoding: .utf8)
        XCTAssertTrue(copper.contains("%TF.FileFunction,Copper,L1,Top*%"))
    }
    func testPowerShortAndBreadboardNets() {
        let p = Part(.power, x: 0, y: 0), g = Part(.ground, x: 0, y: 0)
        let board = Part(.breadboard, x: 0, y: 0), r = Part(.resistor, x: 0, y: 0)
        let circuit = Circuit(parts: [p,g,board,r], wires: [
            Wire(from: p.endpoint("+"), to: board.id + ":hole:A1", color: "red"),
            Wire(from: g.endpoint("GND"), to: board.id + ":hole:E1", color: "black"),
            Wire(from: r.endpoint("1"), to: board.id + ":hole:B1", color: "socket")
        ])
        XCTAssertTrue(SchematicChecks.check(circuit).contains { $0.contains("Power short") })
    }
}
