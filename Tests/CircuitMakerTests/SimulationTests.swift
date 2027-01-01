import XCTest
@testable import CircuitMaker

final class SimulationTests: XCTestCase {
    func testJavaScriptCoreRunsFirmware() async throws {
        let worker = SimulationWorker()
        let circuit = Circuit.example()
        // SBI DDRB,5; SBI PORTB,5; RJMP -1
        try await worker.start(hex: "259a2d9affcf", circuit: circuit)
        let frame = try await worker.step(circuit: nil)
        let led = try XCTUnwrap(circuit.parts.first(where: { $0.kind == .led }))
        XCTAssertGreaterThan(frame.brightness[led.id] ?? 0, 0.7)
        XCTAssertTrue(frame.warnings.isEmpty)
        worker.stop()
    }
}
