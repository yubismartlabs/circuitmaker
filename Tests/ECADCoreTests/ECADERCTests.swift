import XCTest
import ECADCore

final class ECADERCTests: XCTestCase {
    func testBusSignalsConnectIndividuallyAndERCFlagsOutputs() throws {
        func part(_ ref: String, _ type: ElectricalType) -> ECADComponent {
            .init(designator: ref,value: ref,
                  symbol: .init(pins: [.init(pinNumber: "1",pinName: "P",electricalType: type,
                                             position: .init(x: 0,y: 0))]))
        }
        var d = ECADDocument()
        let a = part("U1",.output), b = part("U2",.output), c = part("U3",.input), e = part("U4",.input)
        d.components = [a,b,c,e]
        let bus = ECADBus(sheetID: ECADSheet.rootID,name: "SPI[0..1]",
                          points: [.init(x: 0,y: 0),.init(x: 20,y: 0)])
        d.buses = [bus]
        d.busEntries = [
            .init(busID: bus.id,endpoint: .pin(.init(a.id,"1")),signal: "SPI[0]",position: .init(x: 0,y: 0)),
            .init(busID: bus.id,endpoint: .pin(.init(b.id,"1")),signal: "SPI[0]",position: .init(x: 2,y: 0)),
            .init(busID: bus.id,endpoint: .pin(.init(c.id,"1")),signal: "SPI[1]",position: .init(x: 4,y: 0))
        ]
        let s = try ECADResolver.resolve(d)
        XCTAssertEqual(s.nets["SPI[0]"]?.pins.count,2)
        XCTAssertEqual(s.nets["SPI[1]"]?.pins.count,1)
        let issues = ECADERC.check(s)
        XCTAssertEqual(issues.filter { $0.message.contains("Multiple driven outputs") }.count,2)
        XCTAssertTrue(issues.contains { $0.pin == .init(e.id,"1") && $0.message.contains("Floating") })
    }
}
