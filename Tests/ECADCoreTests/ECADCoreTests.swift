import XCTest
@testable import ECADCore

final class ECADCoreTests: XCTestCase {
    private func component(_ ref: String, sheet: UUID = ECADSheet.rootID) -> ECADComponent {
        ECADComponent(designator: ref, value: "10k",
                      symbol: SchematicSymbol(pins: [
                        SymbolPin(pinNumber: "1", pinName: "A", electricalType: .passive, position: .init(x: 0, y: 0)),
                        SymbolPin(pinNumber: "2", pinName: "B", electricalType: .input, position: .init(x: 2.54, y: 0))
                      ]),
                      footprint: PCBFootprint(pads: [
                        ECADPad(padNumber: "1", position: .init(x: 0, y: 0), size: .init(width: 1, height: 1)),
                        ECADPad(padNumber: "2", position: .init(x: 2.54, y: 0), size: .init(width: 1, height: 1))
                      ]), sheetID: sheet)
    }

    func testHierarchyPortsAndGlobalPower() throws {
        var doc = ECADDocument()
        let child = ECADSheet(name: "Power")
        doc.sheets.append(child)
        let a = component("R1"), b = component("R2", sheet: child.id)
        doc.components = [a,b]
        let port = ECADPort(sheetID: child.id, name: "SIGNAL")
        let entry = ECADSheetEntry(childSheetID: child.id, portID: port.id)
        let g1 = ECADPort(sheetID: ECADSheet.rootID, name: "GND", scope: .globalPower)
        let g2 = ECADPort(sheetID: child.id, name: "GND", scope: .globalPower)
        doc.ports = [port,g1,g2]; doc.sheetEntries = [entry]
        doc.wires = [
            ECADWire(from: .pin(.init(a.id,"1")), to: .sheetEntry(entry.id)),
            ECADWire(from: .pin(.init(b.id,"1")), to: .port(port.id)),
            ECADWire(from: .pin(.init(a.id,"2")), to: .port(g1.id)),
            ECADWire(from: .pin(.init(b.id,"2")), to: .port(g2.id))
        ]
        let result = try ECADResolver.resolve(doc)
        XCTAssertTrue(result.nets.values.contains { $0.pins == [.init(a.id,"1"), .init(b.id,"1")] })
        XCTAssertEqual(result.nets["GND"]?.pins, [.init(a.id,"2"), .init(b.id,"2")])
        XCTAssertEqual(result.airwires.count, 2)
        XCTAssertEqual(result.unplacedComponents, [a.id,b.id])
    }

    func testLocalLabelsStayOnTheirSheetsAndRejectCrossSheetWires() throws {
        var doc = ECADDocument()
        let child = ECADSheet(name: "Sensor")
        doc.sheets.append(child)
        let a = component("R1"), b = component("R2", sheet: child.id)
        doc.components = [a,b]
        doc.labels = [
            ECADNetLabel(name: "DATA", endpoint: .pin(.init(a.id,"1"))),
            ECADNetLabel(name: "DATA", endpoint: .pin(.init(b.id,"1")), sheetID: child.id)
        ]
        let result = try ECADResolver.resolve(doc)
        XCTAssertNotEqual(result.nets["DATA"]?.pins, result.nets["Sensor/DATA"]?.pins)
        doc.wires = [ECADWire(from: .pin(.init(a.id,"1")), to: .pin(.init(b.id,"1")))]
        XCTAssertThrowsError(try ECADResolver.resolve(doc))
    }

    func testPlacementRoutingAndRoundTrip() throws {
        var doc = ECADDocument()
        var a = component("R1")
        let b = component("R2")
        a.supplyInfo = [PartSupplyInfo(manufacturer: "Example", mpn: "R10K", distributor: "DigiKey",
                                       distributorSKU: "123", unitPrice: 0.12, currency: "USD", stockCount: 42,
                                       lifecycleStatus: .active)]
        doc.components = [a,b]
        doc.wires = [ECADWire(from: .pin(.init(a.id,"1")), to: .pin(.init(b.id,"1")))]
        doc.placements = [a.id: .init(position: .init(x: 10,y: 10)),
                          b.id: .init(position: .init(x: 20,y: 10))]
        let data = try JSONEncoder().encode(doc)
        XCTAssertEqual(try JSONDecoder().decode(ECADDocument.self, from: data), doc)
        let before = try ECADResolver.resolve(doc)
        XCTAssertEqual(before.airwires.count, 1)
        XCTAssertNotNil(before.airwires.first?.start)
        doc.traces = [ECADTrace(anchor: .init(a.id,"1"), layer: .topCopper, width: 0.4,
                                points: [.init(x: 10,y: 10), .init(x: 20,y: 10)],
                                connectedPins: [.init(b.id,"1")])]
        XCTAssertTrue(try ECADResolver.resolve(doc).airwires.isEmpty)
        doc.wires = []
        XCTAssertTrue(try ECADResolver.resolve(doc).warnings.contains { $0.contains("no longer matches") })
    }

    func testInvalidHierarchyAndAtomicStore() async throws {
        let a = component("R1")
        try await MainActor.run {
            var doc = ECADDocument(); doc.components = [a]
            let store = try ECADProjectStore(document: doc)
            XCTAssertThrowsError(try store.update { $0.components.append(a) })
            XCTAssertEqual(store.components.count, 1)
            try store.update { $0.placements[a.id] = .init(position: .init(x: 7,y: 9)) }
            store.select(.component(a.id), from: .board3D)
            XCTAssertEqual(store.probe?.pcbCenter, .init(x: 7,y: 9))
            store.select(.pin(.init(a.id, "2")), from: .pcb)
            XCTAssertEqual(store.probe?.schematicCenter, .init(x: 2.54, y: 0))
            store.select(.component(a.id), from: .board3D)
            try store.undo()
            XCTAssertNil(store.probe?.pcbCenter)
            try store.redo()
            XCTAssertEqual(store.probe?.pcbCenter, .init(x: 7,y: 9))
            var invalid = doc
            let id = UUID()
            invalid.sheets.append(.init(id: id, name: "Cycle", parentID: id))
            XCTAssertThrowsError(try ECADResolver.resolve(invalid))
        }
    }
}
