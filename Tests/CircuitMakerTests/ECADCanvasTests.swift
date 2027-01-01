import XCTest
import ECADCore
@testable import CircuitMaker

final class ECADCanvasTests: XCTestCase {
    private func part(_ name: String, x: Double, y: Double) -> ECADComponent {
        ECADComponent(designator: name,value: name,
                      symbol: .init(pins: [.init(pinNumber: "1",pinName: "IN",electricalType: .input,
                                                  position: .init(x: 0,y: 0))]),
                      schematicPosition: .init(x: x,y: y))
    }
    func testOrthogonalRoutingAndJunctionSplit() throws {
        var d = ECADDocument()
        let a = part("U1",x: 0,y: 0), b = part("U2",x: 20,y: 10), c = part("U3",x: 10,y: 20)
        d.components = [a,b,c]
        d.wires = [.init(from: .pin(.init(a.id,"1")),to: .pin(.init(b.id,"1")))]
        let path = ECADCanvasGeometry.path(d.wires[0],in: d)
        XCTAssertEqual(path.count, 3)
        let junction = ECADCanvasGeometry.attach(.init(x: 10,y: 0),in: &d,sheet: ECADSheet.rootID,tolerance: 0.1)
        d.wires.append(.init(from: junction,to: .pin(.init(c.id,"1"))))
        let snapshot = try ECADResolver.resolve(d)
        XCTAssertTrue(snapshot.nets.values.contains { $0.pins.count == 3 })
        XCTAssertEqual(d.junctions.count,1)
        d.components[0].schematicPosition = .init(x: 3,y: 7)
        for wire in d.wires {
            let p = ECADCanvasGeometry.path(wire,in: d)
            for i in 0..<(p.count-1) { XCTAssertTrue(p[i].x == p[i+1].x || p[i].y == p[i+1].y) }
        }
    }
    func testLegacyCircuitConversion() throws {
        let d = try ECADCatalog.importCircuit(.example())
        let s = try ECADResolver.resolve(d)
        XCTAssertEqual(d.components.count,3)
        XCTAssertTrue(s.nets.values.contains { $0.pins.count == 2 })
        XCTAssertTrue(d.ports.contains { $0.name == "GND" })
        XCTAssertEqual(try JSONDecoder().decode(ECADDocument.self,from: JSONEncoder().encode(d)),d)
    }
    func testLegacyPCBMigrationPreservesPlacementAndCopper() throws {
        var circuit = Circuit.example()
        var board = PCBLayout()
        board.synchronize(circuit)
        let part = try XCTUnwrap(circuit.parts.first { $0.kind == .uno })
        let i = try XCTUnwrap(board.footprints.firstIndex { $0.id == part.id })
        board.footprints[i].placed = true
        board.footprints[i].x = 35
        board.footprints[i].y = 25
        board.footprints[i].rotation = 90
        let pin = try XCTUnwrap(part.pins.first)
        board.traces = [.init(terminal: part.endpoint(pin),layer: .top,width: 0.4,
                              points: [.init(35,25),.init(40,25)])]
        board.vias = [.init(terminal: part.endpoint(pin),point: .init(40,25))]
        circuit.pcb = board
        let d = try ECADCatalog.importCircuit(circuit)
        _ = try ECADResolver.resolve(d)
        let id = try XCTUnwrap(UUID(uuidString: part.id))
        XCTAssertEqual(d.placements[id]?.position,.init(x: 35,y: 25))
        XCTAssertEqual(d.placements[id]?.rotation,90)
        XCTAssertEqual(d.traces.count,1)
        XCTAssertEqual(d.vias.count,1)
        XCTAssertFalse(d.components.first { $0.id == id }?.footprint.silkscreen.isEmpty ?? true)
    }
    func testSnapAndProjection() {
        XCTAssertEqual(ECADCanvasGeometry.snap(.init(x: 3,y: 5)),.init(x: 2.54,y: 5.08))
        XCTAssertEqual(ECADCanvasGeometry.project(.init(x: 4,y: 9),.init(x: 0,y: 0),.init(x: 10,y: 0)),
                       .init(x: 4,y: 0))
    }
}
