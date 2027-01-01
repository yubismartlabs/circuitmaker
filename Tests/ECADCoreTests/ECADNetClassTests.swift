import XCTest
@testable import ECADCore

final class ECADNetClassTests: XCTestCase {
    private func component(_ name: String, width: Double = 1, height: Double = 1) -> ECADComponent {
        .init(designator: name, value: name,
              symbol: .init(pins: [.init(pinNumber: "1", pinName: "P", electricalType: .passive,
                                         position: .init(x: 0, y: 0))]),
              footprint: .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                                            size: .init(width: width, height: height))]))
    }

    func testRuleResolutionPriorityGlobsAndDefaults() {
        var board = ECADBoard()
        board.clearance = 0.25
        board.traceWidth = 0.4
        board.viaDiameter = 0.8
        board.viaDrill = 0.4
        let power = ECADNetClass(name: "Power", patterns: ["+*", "gnd", "vcc*"], clearance: 0.3,
                                 traceWidth: 0.8, viaDiameter: 1.0, viaDrill: 0.5, priority: 10)
        let high = ECADNetClass(name: "HighVoltage", patterns: ["+5V", "HV_?"], clearance: 0.8,
                                traceWidth: 0.6, minTraceWidth: 0.5, viaDiameter: 1.2, viaDrill: 0.6, priority: 20)
        let tie = ECADNetClass(name: "TieLoser", patterns: ["+5V"], clearance: 0.1,
                               traceWidth: 0.1, viaDiameter: 0.5, viaDrill: 0.2, priority: 20)
        board.netClasses = [power, high, tie]
        let snapshot = try! ECADResolver.resolve({ var d = ECADDocument(); d.board = board; return d }())

        let gnd = ECADRules.rule(for: "GND", board: board)
        XCTAssertEqual(gnd.className, "Power")
        XCTAssertEqual(gnd.netClassID, power.id)
        XCTAssertEqual(gnd.clearance, 0.3)
        XCTAssertEqual(gnd.traceWidth, 0.8)
        XCTAssertNil(gnd.minTraceWidth)

        // Higher priority beats an earlier class; equal priority keeps the earlier class.
        let five = ECADRules.rule(for: "+5V", board: board)
        XCTAssertEqual(five.className, "HighVoltage")
        XCTAssertEqual(five.minTraceWidth, 0.5)
        XCTAssertEqual(five.viaDiameter, 1.2)
        XCTAssertEqual(five.viaDrill, 0.6)

        // Wildcards are case-insensitive and support `?`.
        XCTAssertEqual(ECADRules.rule(for: "VCC_3V3", board: board).className, "Power")
        XCTAssertEqual(ECADRules.rule(for: "HV_A", board: board).className, "HighVoltage")
        XCTAssertEqual(ECADRules.rule(for: "HV_AB", board: board).className, "Default")

        let sig = ECADRules.rule(for: "SIG", board: board)
        XCTAssertEqual(sig.className, ECADRules.defaultClassName)
        XCTAssertNil(sig.netClassID)
        XCTAssertEqual(sig.clearance, 0.25)
        XCTAssertEqual(sig.traceWidth, 0.4)
        XCTAssertEqual(sig.viaDiameter, 0.8)
        XCTAssertEqual(sig.viaDrill, 0.4)
        XCTAssertEqual(ECADRules.rule(for: nil, board: board), sig)

        // Two-net clearance is the larger of the two effective rules.
        XCTAssertEqual(ECADRules.clearance(between: "SIG", and: "GND", board: board), 0.3)
        XCTAssertEqual(ECADRules.clearance(between: "SIG", and: "+5V", board: board), 0.8)
        XCTAssertEqual(ECADRules.clearance(between: "SIG", and: "OTHER", board: board), 0.25)
        XCTAssertEqual(ECADRules.maximumClearance(board), 0.8)
        XCTAssertEqual(snapshot.netRules.count, 0)
    }

    func testSnapshotCarriesResolvedRulesForEveryNet() throws {
        var d = ECADDocument()
        let a = component("A"), b = component("B")
        d.components = [a, b]
        d.wires = [.init(from: .pin(.init(a.id, "1")), to: .pin(.init(b.id, "1")))]
        d.labels = [.init(name: "+5V", endpoint: .pin(.init(a.id, "1")))]
        d.board.netClasses = [.init(name: "Power", patterns: ["+*"], clearance: 0.6,
                                    traceWidth: 0.9, minTraceWidth: 0.7, viaDiameter: 1.0, viaDrill: 0.5)]
        let snapshot = try ECADResolver.resolve(d)
        let rule = try XCTUnwrap(snapshot.netRules["+5V"])
        XCTAssertEqual(rule.className, "Power")
        XCTAssertEqual(rule.clearance, 0.6)
        XCTAssertEqual(rule.minTraceWidth, 0.7)
        XCTAssertEqual(rule.traceWidth, 0.9)
    }

    func testNetClassValidationErrors() throws {
        func document(_ classes: [ECADNetClass]) -> ECADDocument {
            var d = ECADDocument()
            d.board.netClasses = classes
            return d
        }
        let valid = ECADNetClass(name: "Power", patterns: ["+*"], clearance: 0.3,
                                 traceWidth: 0.8, viaDiameter: 1.0, viaDrill: 0.5)
        XCTAssertNoThrow(try ECADResolver.resolve(document([valid])))
        // Duplicate names are rejected case-insensitively.
        var duplicate = valid; duplicate.id = UUID(); duplicate.name = "power"
        XCTAssertThrowsError(try ECADResolver.resolve(document([valid, duplicate])))
        // Duplicate IDs are rejected.
        var sameID = valid; sameID.name = "Other"
        XCTAssertThrowsError(try ECADResolver.resolve(document([valid, sameID])))
        // Empty or missing patterns.
        var noPatterns = valid; noPatterns.id = UUID(); noPatterns.name = "Empty"; noPatterns.patterns = []
        XCTAssertThrowsError(try ECADResolver.resolve(document([noPatterns])))
        // Via drill must be smaller than the via diameter.
        var badVia = valid; badVia.id = UUID(); badVia.name = "BadVia"; badVia.viaDiameter = 0.5
        XCTAssertThrowsError(try ECADResolver.resolve(document([badVia])))
        // Non-positive dimensions and minimum width are rejected.
        var badWidth = valid; badWidth.id = UUID(); badWidth.name = "BadWidth"; badWidth.traceWidth = 0
        XCTAssertThrowsError(try ECADResolver.resolve(document([badWidth])))
        var badMin = valid; badMin.id = UUID(); badMin.name = "BadMin"; badMin.minTraceWidth = -0.1
        XCTAssertThrowsError(try ECADResolver.resolve(document([badMin])))
        var badClearance = valid; badClearance.id = UUID(); badClearance.name = "BadClearance"; badClearance.clearance = .nan
        XCTAssertThrowsError(try ECADResolver.resolve(document([badClearance])))
        // Too many classes.
        let many = (0..<65).map { i in
            ECADNetClass(name: "C\(i)", patterns: ["N\(i)"], clearance: 0.25,
                         traceWidth: 0.4, viaDiameter: 0.8, viaDrill: 0.4)
        }
        XCTAssertThrowsError(try ECADResolver.resolve(document(many)))
    }

    func testNetClassRoundTripAndLegacyBoardDecode() throws {
        var d = ECADDocument()
        d.board.netClasses = [.init(name: "Power", patterns: ["+*"], clearance: 0.35,
                                    traceWidth: 0.7, minTraceWidth: 0.3, viaDiameter: 1.0, viaDrill: 0.5,
                                    priority: 5)]
        let data = try JSONEncoder().encode(d)
        XCTAssertEqual(try JSONDecoder().decode(ECADDocument.self, from: data), d)
        // Boards written before net classes existed must still decode.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var board = try XCTUnwrap(object["board"] as? [String: Any])
        board.removeValue(forKey: "netClasses")
        object["board"] = board
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(ECADDocument.self, from: legacy)
        XCTAssertTrue(decoded.board.netClasses.isEmpty)
        XCTAssertEqual(decoded.board.clearance, d.board.clearance)
    }

    func testDRCEnforcesClassClearance() throws {
        var d = ECADDocument()
        let hv = component("HV1"), sig = component("SIG1")
        d.components = [hv, sig]
        d.placements = [hv.id: .init(position: .init(x: 10, y: 10)),
                        sig.id: .init(position: .init(x: 11.4, y: 10))]
        let ph = PinReference(hv.id, "1"), ps = PinReference(sig.id, "1")
        d.labels = [.init(name: "HV", endpoint: .pin(ph)), .init(name: "SIG", endpoint: .pin(ps))]
        d.traces = [.init(anchor: ph, layer: .topCopper, width: 0.4,
                          points: [.init(x: 10, y: 10), .init(x: 10, y: 20)])]
        // Gap between the HV pad/trace copper and the SIG pad (left edge x = 10.9) is 0.40/0.70 mm.
        // That clears the 0.25 mm board default but violates the 0.8 mm class clearance.
        XCTAssertTrue(ECADBoardChecks.check(try ECADResolver.resolve(d)).isEmpty)
        d.board.netClasses = [.init(name: "HV", patterns: ["HV"], clearance: 0.8,
                                    traceWidth: 0.6, viaDiameter: 1.0, viaDrill: 0.5)]
        let issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        XCTAssertTrue(issues.contains { $0.id.hasPrefix("clearance:") && $0.message.contains("0.80 mm required") },
                      "\(issues.map(\.message))")
    }

    func testDRCEnforcesMinimumTraceWidth() throws {
        var d = ECADDocument()
        let pwr = component("PWR1")
        d.components = [pwr]
        d.placements = [pwr.id: .init(position: .init(x: 20, y: 20))]
        let pin = PinReference(pwr.id, "1")
        d.labels = [.init(name: "PWR_5V", endpoint: .pin(pin))]
        d.board.netClasses = [.init(name: "Power", patterns: ["PWR*"], clearance: 0.25,
                                    traceWidth: 0.6, minTraceWidth: 0.5, viaDiameter: 0.9, viaDrill: 0.45)]
        d.traces = [.init(anchor: pin, layer: .topCopper, width: 0.4,
                          points: [.init(x: 20, y: 20), .init(x: 30, y: 20)])]
        var issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        XCTAssertTrue(issues.contains { $0.id.hasPrefix("width:") && $0.message.contains("class Power") },
                      "\(issues.map(\.message))")
        d.traces[0].width = 0.5
        issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        XCTAssertFalse(issues.contains { $0.id.hasPrefix("width:") }, "\(issues.map(\.message))")
    }

    func testRouterHonorsClassClearance() throws {
        var d = ECADDocument()
        let a = component("A"), b = component("B"), obstacle = component("HV1")
        d.components = [a, b, obstacle]
        d.placements = [a.id: .init(position: .init(x: 10, y: 15)),
                        b.id: .init(position: .init(x: 30, y: 15)),
                        obstacle.id: .init(position: .init(x: 20, y: 16.05))]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1"), ph = PinReference(obstacle.id, "1")
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        d.labels = [.init(name: "HV", endpoint: .pin(ph))]
        // Gap from a 0.4 mm trace on y = 15 to the obstacle pad (bottom edge y = 15.55) is 0.35 mm.
        let defaultPlan = ECADRouter.plan(from: .init(x: 10, y: 15), to: .init(x: 30, y: 15), anchor: pa,
                                          layer: .topCopper, width: 0.4, mode: .walkaround, corner: .diagonalFirst,
                                          snapshot: try ECADResolver.resolve(d))
        XCTAssertTrue(defaultPlan.valid, defaultPlan.message)
        XCTAssertEqual(defaultPlan.points.count, 2)

        d.board.netClasses = [.init(name: "HV", patterns: ["HV"], clearance: 0.6,
                                    traceWidth: 0.6, viaDiameter: 1.0, viaDrill: 0.5)]
        let snap = try ECADResolver.resolve(d)
        let classPlan = ECADRouter.plan(from: .init(x: 10, y: 15), to: .init(x: 30, y: 15), anchor: pa,
                                        layer: .topCopper, width: 0.4, mode: .walkaround, corner: .diagonalFirst,
                                        snapshot: snap)
        XCTAssertTrue(classPlan.valid, classPlan.message)
        XCTAssertGreaterThan(classPlan.points.count, 2, "Class clearance should force a detour")
        let trace = ECADTrace(anchor: pa, layer: .topCopper, width: 0.4, points: classPlan.points, connectedPins: [pb])
        d.traces = [trace]
        let checked = try ECADResolver.resolve(d)
        XCTAssertFalse(ECADBoardChecks.check(checked).contains { $0.id.hasPrefix("clearance:") || $0.id.hasPrefix("edge:") },
                       "\(ECADBoardChecks.check(checked).map(\.message))")
        // A via on the HV class uses the class clearance for the collision check.
        XCTAssertFalse(ECADRouter.viaIsClear(.init(anchor: pa, position: .init(x: 20, y: 14.6)), snapshot: snap))
        XCTAssertTrue(ECADRouter.viaIsClear(.init(anchor: pa, position: .init(x: 14, y: 12)), snapshot: snap))
    }
}
