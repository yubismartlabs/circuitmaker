import XCTest
import ECADCore

final class ECADRoutingTests: XCTestCase {
    private func component(_ name: String, _ width: Double = 1, _ height: Double = 1) -> ECADComponent {
        .init(designator: name,value: name,
              symbol: .init(pins: [.init(pinNumber: "1",pinName: "P",electricalType: .passive,
                                         position: .init(x: 0,y: 0))]),
              footprint: .init(pads: [.init(padNumber: "1",position: .init(x: 0,y: 0),
                                            size: .init(width: width,height: height))]))
    }
    func testWalkaroundAndClearance() throws {
        var d = ECADDocument()
        let a = component("U1"), b = component("U2"), obstacle = component("U3",2,6)
        d.components = [a,b,obstacle]
        d.placements = [a.id: .init(position: .init(x: 10,y: 15)),
                        b.id: .init(position: .init(x: 30,y: 15)),
                        obstacle.id: .init(position: .init(x: 20,y: 15))]
        let pa = PinReference(a.id,"1"), pb = PinReference(b.id,"1")
        d.wires = [.init(from: .pin(pa),to: .pin(pb))]
        let snap = try ECADResolver.resolve(d)
        let plan = ECADRouter.plan(from: .init(x: 10,y: 15),to: .init(x: 30,y: 15),anchor: pa,
                                   layer: .topCopper,width: 0.4,mode: .walkaround,corner: .diagonalFirst,snapshot: snap)
        XCTAssertTrue(plan.valid,plan.message)
        XCTAssertGreaterThan(plan.points.count,2)
        d.traces = [.init(anchor: pa,layer: .topCopper,width: 0.4,points: plan.points,connectedPins: [pb])]
        let checked = try ECADResolver.resolve(d)
        XCTAssertTrue(checked.airwires.isEmpty)
        XCTAssertTrue(ECADBoardChecks.check(checked).isEmpty)
    }
    func testShovePreservesTraceEndpoints() throws {
        var d = ECADDocument()
        let a = component("U1"), b = component("U2"), c = component("U3"), e = component("U4")
        d.components = [a,b,c,e]
        d.placements = [a.id: .init(position: .init(x: 10,y: 15)), b.id: .init(position: .init(x: 30,y: 15)),
                        c.id: .init(position: .init(x: 5,y: 15.2)), e.id: .init(position: .init(x: 35,y: 15.2))]
        let pa = PinReference(a.id,"1"), pb = PinReference(b.id,"1")
        let pc = PinReference(c.id,"1"), pe = PinReference(e.id,"1")
        d.wires = [.init(from: .pin(pa),to: .pin(pb)), .init(from: .pin(pc),to: .pin(pe))]
        let old = ECADTrace(anchor: pc,layer: .topCopper,width: 0.4,
                            points: [.init(x: 5,y: 15.2),.init(x: 35,y: 15.2)],connectedPins: [pe])
        d.traces = [old]
        let plan = ECADRouter.plan(from: .init(x: 10,y: 15),to: .init(x: 30,y: 15),anchor: pa,
                                   layer: .topCopper,width: 0.4,mode: .shove,corner: .diagonalFirst,
                                   snapshot: try ECADResolver.resolve(d))
        XCTAssertTrue(plan.valid,plan.message)
        XCTAssertEqual(plan.replacements.count,1)
        XCTAssertEqual(plan.replacements.first?.points.first,old.points.first)
        XCTAssertEqual(plan.replacements.first?.points.last,old.points.last)
    }
    func testViaAndPourAvoidForeignCopper() throws {
        var d = ECADDocument()
        d.board.outline = [.init(x: 0,y: 0),.init(x: 20,y: 0),.init(x: 20,y: 20),.init(x: 0,y: 20)]
        let a = component("U1",2,2), b = component("U2",2,2)
        d.components = [a,b]
        d.placements = [a.id: .init(position: .init(x: 4,y: 4)), b.id: .init(position: .init(x: 10,y: 10))]
        let pin = PinReference(a.id,"1"), snap = try ECADResolver.resolve(d)
        XCTAssertFalse(ECADRouter.viaIsClear(.init(anchor: pin,position: .init(x: 10,y: 10)),snapshot: snap))
        XCTAssertTrue(ECADRouter.viaIsClear(.init(anchor: pin,position: .init(x: 5,y: 5)),snapshot: snap))
        let pour = ECADPour(anchor: pin,layer: .topCopper,boundary: d.board.outline,thermalRelief: false)
        let spans = ECADPourEngine.fill(pour,snapshot: snap)
        XCTAssertFalse(spans.isEmpty)
        XCTAssertFalse(spans.contains { $0.x <= 10 && $0.x+$0.width >= 10 && $0.y <= 10 && $0.y+$0.height >= 10 })
    }
    func testOutlineAndStackValidation() throws {
        var d = ECADDocument()
        d.board.copperLayers = [.topCopper,.innerCopper1,.innerCopper2,.bottomCopper]
        XCTAssertNoThrow(try ECADResolver.resolve(d))
        d.board.outline = [.init(x: 0,y: 0),.init(x: 10,y: 10),.init(x: 0,y: 10),.init(x: 10,y: 0)]
        XCTAssertThrowsError(try ECADResolver.resolve(d))
    }
    func testDisconnectedCopperRestoresAirwire() throws {
        var d = ECADDocument()
        let a = component("U1"), b = component("U2")
        let pa = PinReference(a.id,"1"), pb = PinReference(b.id,"1")
        d.components = [a,b]
        d.placements = [a.id: .init(position: .init(x: 5,y: 5)),b.id: .init(position: .init(x: 20,y: 5))]
        d.wires = [.init(from: .pin(pa),to: .pin(pb))]
        d.traces = [.init(anchor: pa,layer: .topCopper,width: 0.4,
                          points: [.init(x: 5,y: 5),.init(x: 10,y: 5)]),
                    .init(anchor: pa,layer: .topCopper,width: 0.4,
                          points: [.init(x: 15,y: 5),.init(x: 20,y: 5)],connectedPins: [pb])]
        let s = try ECADResolver.resolve(d)
        XCTAssertEqual(s.airwires.count,1)
        XCTAssertTrue(s.warnings.contains { $0.contains("does not physically connect") })
        d.traces.append(.init(anchor: pa,layer: .topCopper,width: 0.4,points: [.init(x: 10,y: 5),.init(x: 15,y: 5)]))
        XCTAssertTrue(try ECADResolver.resolve(d).airwires.isEmpty)
    }
    func testPourConnectsClearPads() throws {
        var d = ECADDocument()
        let a = component("U1"), b = component("U2")
        let pa = PinReference(a.id,"1"), pb = PinReference(b.id,"1")
        d.components = [a,b]
        d.placements = [a.id: .init(position: .init(x: 5,y: 5)),b.id: .init(position: .init(x: 20,y: 5))]
        d.wires = [.init(from: .pin(pa),to: .pin(pb))]
        d.pours = [.init(anchor: pa,layer: .topCopper,boundary: d.board.outline)]
        XCTAssertTrue(try ECADResolver.resolve(d).airwires.isEmpty)
    }
    func testViaConnectsCopperLayers() throws {
        var d = ECADDocument()
        let a = component("U1"), b = component("U2")
        let pa = PinReference(a.id,"1"), pb = PinReference(b.id,"1")
        d.components = [a,b]
        d.placements = [a.id: .init(position: .init(x: 5,y: 5)),
                        b.id: .init(position: .init(x: 20,y: 5),bottom: true)]
        d.wires = [.init(from: .pin(pa),to: .pin(pb))]
        d.traces = [.init(anchor: pa,layer: .topCopper,width: 0.4,points: [.init(x: 5,y: 5),.init(x: 12,y: 5)]),
                    .init(anchor: pa,layer: .bottomCopper,width: 0.4,points: [.init(x: 12,y: 5),.init(x: 20,y: 5)])]
        XCTAssertEqual(try ECADResolver.resolve(d).airwires.count,1)
        d.vias = [.init(anchor: pa,position: .init(x: 12,y: 5))]
        XCTAssertTrue(try ECADResolver.resolve(d).airwires.isEmpty)
    }
    func testMechanicalHoleBlocksCopperButModuleHoleDoesNot() throws {
        var d = ECADDocument()
        var a = component("U1")
        a.footprint.holes = [.init(position: .init(x: 5,y: 0),diameter: 2),
                             .init(position: .init(x: 10,y: 0),diameter: 2,drillOnBoard: false)]
        d.components = [a]
        d.placements[a.id] = .init(position: .init(x: 10,y: 10))
        let pin = PinReference(a.id,"1")
        let snap = try ECADResolver.resolve(d)
        XCTAssertFalse(ECADRouter.viaIsClear(.init(anchor: pin,position: .init(x: 15,y: 10)),snapshot: snap))
        XCTAssertTrue(ECADRouter.viaIsClear(.init(anchor: pin,position: .init(x: 20,y: 10)),snapshot: snap))
    }
}
