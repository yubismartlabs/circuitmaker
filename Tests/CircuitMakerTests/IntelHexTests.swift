import XCTest
@testable import CircuitMaker

final class IntelHexTests: XCTestCase {
    func testDecodeValidRecord() throws {
        let hex = try IntelHex.decode(":02000000259A3F\n:00000001FF")
        XCTAssertTrue(hex.hasPrefix("259a"))
        XCTAssertEqual(hex.count, 65536)
    }
    func testRejectCorruptChecksum() {
        XCTAssertThrowsError(try IntelHex.decode(":02000000259A00\n:00000001FF"))
    }
    func testRequireEndRecord() {
        XCTAssertThrowsError(try IntelHex.decode(":02000000259A3F"))
    }
}
