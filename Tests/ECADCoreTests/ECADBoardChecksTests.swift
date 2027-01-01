import XCTest
@testable import ECADCore

final class ECADBoardChecksTests: XCTestCase {
    private func part(_ name: String, pad: ECADPad? = nil, courtyard: ECADBounds? = nil,
                      holes: [ECADMechanicalHole] = [], needsReview: Bool = false) -> ECADComponent {
        let pads = pad.map { [$0] } ?? []
        let numbers = pads.isEmpty ? ["1"] : pads.map(\.padNumber)
        return ECADComponent(designator: name, value: name,
                              symbol: .init(pins: numbers.map {
                                  .init(pinNumber: $0, pinName: "P", electricalType: .passive, position: .init(x: 0, y: 0))
                              }),
                              footprint: .init(pads: pads, courtyard: courtyard, needsReview: needsReview, holes: holes))
    }

    private func smd(_ number: String = "1", width: Double = 0.5, height: Double = 0.5) -> ECADPad {
        .init(padNumber: number, position: .init(x: 0, y: 0), size: .init(width: width, height: height))
    }

    private func throughHole(_ number: String = "1", size: Double = 1.6, drill: Double = 0.8) -> ECADPad {
        .init(padNumber: number, position: .init(x: 0, y: 0), size: .init(width: size, height: size),
              drillDiameter: drill)
    }

    func testBoardCheckDefaultsLegacyDecodeAndValidation() throws {
        let defaults = ECADBoard()
        XCTAssertEqual(defaults.holeClearance, 0.25)
        XCTAssertEqual(defaults.minAnnularRing, 0.15)
        XCTAssertEqual(defaults.courtyardClearance, 0)

        var d = ECADDocument()
        d.board.holeClearance = 0.4
        d.board.minAnnularRing = 0.2
        d.board.courtyardClearance = 0.1
        let data = try JSONEncoder().encode(d)
        XCTAssertEqual(try JSONDecoder().decode(ECADDocument.self, from: data), d)

        // Boards written before the manufacturing checks existed still decode with defaults.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var rawBoard = try XCTUnwrap(object["board"] as? [String: Any])
        rawBoard.removeValue(forKey: "holeClearance")
        rawBoard.removeValue(forKey: "minAnnularRing")
        rawBoard.removeValue(forKey: "courtyardClearance")
        object["board"] = rawBoard
        let legacy = try JSONDecoder().decode(ECADDocument.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(legacy.board.holeClearance, 0.25)
        XCTAssertEqual(legacy.board.minAnnularRing, 0.15)
        XCTAssertEqual(legacy.board.courtyardClearance, 0)

        var invalid = ECADDocument()
        invalid.board.holeClearance = -0.1
        XCTAssertThrowsError(try ECADResolver.resolve(invalid)) { error in
            XCTAssertTrue(error.localizedDescription.contains("hole clearance"), error.localizedDescription)
        }
        invalid = ECADDocument()
        invalid.board.minAnnularRing = .nan
        XCTAssertThrowsError(try ECADResolver.resolve(invalid)) { error in
            XCTAssertTrue(error.localizedDescription.contains("annular ring"), error.localizedDescription)
        }
        invalid = ECADDocument()
        invalid.board.courtyardClearance = -1
        XCTAssertThrowsError(try ECADResolver.resolve(invalid)) { error in
            XCTAssertTrue(error.localizedDescription.contains("courtyard"), error.localizedDescription)
        }
        var zero = ECADDocument()
        zero.board.holeClearance = 0
        zero.board.minAnnularRing = 0
        zero.board.courtyardClearance = 0
        XCTAssertNoThrow(try ECADResolver.resolve(zero))
    }

    func testCourtyardOverlapAndClearance() throws {
        var d = ECADDocument()
        let court = ECADBounds(x: -1, y: -1, width: 2, height: 2)
        let a = part("U1", pad: smd(), courtyard: court)
        let b = part("R1", pad: smd(), courtyard: court)
        d.components = [a, b]
        d.placements = [a.id: .init(position: .init(x: 10, y: 10)),
                        b.id: .init(position: .init(x: 11.5, y: 10))]

        var issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        var courtyards = issues.filter { $0.kind == .courtyard }
        XCTAssertEqual(courtyards.count, 1)
        let overlap = courtyards[0]
        XCTAssertTrue(overlap.id.hasPrefix("courtyard:"))
        XCTAssertTrue(overlap.message.contains("Courtyard overlap between U1 and R1"), overlap.message)
        XCTAssertTrue(overlap.message.contains("0.50 mm"), overlap.message)
        XCTAssertEqual(overlap.severity, .error)
        XCTAssertNotNil(overlap.position)

        // A 0.5 mm gap passes the default courtyard clearance of zero.
        d.placements[b.id]?.position = .init(x: 12.5, y: 10)
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(d)).contains { $0.kind == .courtyard })

        // Requiring more clearance flags the same gap and reports both values.
        d.board.courtyardClearance = 0.75
        issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        courtyards = issues.filter { $0.kind == .courtyard }
        XCTAssertEqual(courtyards.count, 1)
        XCTAssertTrue(courtyards[0].message.contains("Courtyard clearance 0.50 mm"), courtyards[0].message)
        XCTAssertTrue(courtyards[0].message.contains("0.75 mm required"), courtyards[0].message)

        // A 0.10 mm clearance passes with a 0.75 mm gap; a diagonal gap is measured exactly.
        d.board.courtyardClearance = 0.1
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(d)).contains { $0.kind == .courtyard })
        d.placements[b.id]?.position = .init(x: 12.7, y: 12.7)
        d.board.courtyardClearance = 1.1
        issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        XCTAssertTrue(issues.contains { $0.kind == .courtyard && $0.message.contains("Courtyard clearance 0.99 mm") },
                      "\(issues.map(\.message))")
    }

    func testCourtyardHonorsRotationAndSide() throws {
        var d = ECADDocument()
        let centered = ECADBounds(x: -1, y: -1, width: 2, height: 2)
        let a = part("U1", pad: smd(), courtyard: centered)
        let b = part("U2", pad: smd(), courtyard: centered)
        d.components = [a, b]
        d.placements = [a.id: .init(position: .init(x: 10, y: 10)),
                        b.id: .init(position: .init(x: 12.2, y: 10))]
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(d)).contains { $0.kind == .courtyard })

        // Rotating the second courtyard 45 degrees swings its corner into the first.
        d.placements[b.id]?.rotation = 45
        var issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        XCTAssertEqual(issues.filter { $0.kind == .courtyard }.count, 1)

        // Bottom-side placement mirrors the courtyard around its placement origin.
        let offset = ECADBounds(x: 0, y: -1, width: 2, height: 2)
        let top = part("U3", pad: smd(), courtyard: offset)
        let bottom = part("U4", pad: smd(), courtyard: offset)
        d.components = [top, bottom]
        d.placements = [top.id: .init(position: .init(x: 10, y: 10)),
                        bottom.id: .init(position: .init(x: 12.2, y: 10))]
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(d)).contains { $0.kind == .courtyard })
        d.placements[bottom.id]?.bottom = true
        issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        XCTAssertTrue(issues.contains {
            $0.kind == .courtyard && $0.message.contains("U3") && $0.message.contains("U4")
        }, "\(issues.map(\.message))")

        // Components without courtyards or without placements are ignored.
        let c = part("C1", pad: smd(), courtyard: nil)
        d.components.append(c)
        d.placements[c.id] = .init(position: .init(x: 10, y: 10))
        d.placements[top.id] = .init(position: .init(x: 30, y: 30))
        d.placements[bottom.id] = nil
        d.components.append(part("U5", pad: smd(), courtyard: centered))
        issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        XCTAssertFalse(issues.contains { $0.kind == .courtyard }, "\(issues.map(\.message))")
    }

    func testHoleSpacingBetweenPads() throws {
        var d = ECADDocument()
        let a = part("J1", pad: throughHole())
        let b = part("J2", pad: throughHole())
        d.components = [a, b]
        d.placements = [a.id: .init(position: .init(x: 10, y: 10)),
                        b.id: .init(position: .init(x: 11, y: 10))]

        var issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        var holes = issues.filter { $0.kind == .holeSpacing }
        XCTAssertEqual(holes.count, 1)
        let close = holes[0]
        XCTAssertTrue(close.id.hasPrefix("hole:"))
        XCTAssertTrue(close.message.contains("J1 pad 1"), close.message)
        XCTAssertTrue(close.message.contains("J2 pad 1"), close.message)
        XCTAssertTrue(close.message.contains("0.20 mm"), close.message)
        XCTAssertTrue(close.message.contains("0.25 mm required"), close.message)
        XCTAssertEqual(close.severity, .error)

        // A 0.30 mm drill gap passes the default 0.25 mm rule.
        d.placements[b.id]?.position = .init(x: 11.1, y: 10)
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(d)).contains { $0.kind == .holeSpacing })

        // Raising the rule flags it again.
        d.board.holeClearance = 0.4
        holes = ECADBoardChecks.check(try ECADResolver.resolve(d)).filter { $0.kind == .holeSpacing }
        XCTAssertEqual(holes.count, 1)
        XCTAssertTrue(holes[0].message.contains("0.30 mm"), holes[0].message)

        // Overlapping holes are still reported when hole clearance is zero.
        d.board.holeClearance = 0
        d.placements[b.id]?.position = .init(x: 10.5, y: 10)
        holes = ECADBoardChecks.check(try ECADResolver.resolve(d)).filter { $0.kind == .holeSpacing }
        XCTAssertEqual(holes.count, 1)
        XCTAssertTrue(holes[0].message.contains("Holes overlap"), holes[0].message)
        // A positive non-overlapping gap is accepted with zero clearance.
        d.placements[b.id]?.position = .init(x: 10.9, y: 10)
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(d)).contains { $0.kind == .holeSpacing })
    }

    func testHoleSpacingIncludesViasAndBoardDrilledHoles() throws {
        var d = ECADDocument()
        let h = part("H1", holes: [.init(position: .init(x: 0, y: 0), diameter: 1.0),
                                    .init(position: .init(x: 0.9, y: 0), diameter: 1.0, drillOnBoard: false)])
        let u = part("U1", pad: smd())
        d.components = [h, u]
        d.placements = [h.id: .init(position: .init(x: 20, y: 20)), u.id: .init(position: .init(x: 5, y: 5))]
        // The visual-only second hole and the unplaced via do not contribute drills.
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(d)).contains { $0.kind == .holeSpacing })

        let anchor = PinReference(u.id, "1")
        d.vias = [.init(anchor: anchor, position: .init(x: 20.8, y: 20), diameter: 0.8, drill: 0.4)]
        let issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        let holes = issues.filter { $0.kind == .holeSpacing }
        XCTAssertEqual(holes.count, 1)
        XCTAssertTrue(holes[0].message.contains("H1 hole 1"), holes[0].message)
        XCTAssertTrue(holes[0].message.contains("Via"), holes[0].message)
        XCTAssertTrue(holes[0].message.contains("0.10 mm"), holes[0].message)

        // Unplacing the footprint removes its holes from the check.
        d.placements[h.id] = nil
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(d)).contains { $0.kind == .holeSpacing })
    }

    func testAnnularRingRulesForPadsAndVias() throws {
        var d = ECADDocument()
        // Minimum pad dimension is 1.0 mm, so a 0.9 mm drill leaves a 0.05 mm ring.
        let pad = ECADPad(padNumber: "1", position: .init(x: 0, y: 0), size: .init(width: 1.2, height: 1.0),
                          drillDiameter: 0.9)
        let a = part("J1", pad: pad)
        d.components = [a]
        d.placements[a.id] = .init(position: .init(x: 10, y: 10))

        var issues = ECADBoardChecks.check(try ECADResolver.resolve(d))
        var rings = issues.filter { $0.kind == .annularRing }
        XCTAssertEqual(rings.count, 1)
        XCTAssertTrue(rings[0].id.hasPrefix("padring:"))
        XCTAssertTrue(rings[0].message.contains("J1 pad 1 annular ring 0.05 mm"), rings[0].message)
        XCTAssertEqual(rings[0].layer, .topCopper)

        // Lowering the minimum accepts the same pad.
        d.board.minAnnularRing = 0.05
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(d)).contains { $0.kind == .annularRing })

        // A drill larger than the pad produces a negative ring and reports the bottom layer.
        d.board.minAnnularRing = 0.15
        d.components[0].footprint.pads[0].drillDiameter = 1.3
        d.placements[a.id]?.bottom = true
        rings = ECADBoardChecks.check(try ECADResolver.resolve(d)).filter { $0.kind == .annularRing }
        XCTAssertEqual(rings.count, 1)
        XCTAssertTrue(rings[0].message.contains("annular ring -0.15 mm"), rings[0].message)
        XCTAssertEqual(rings[0].layer, .bottomCopper)

        // Vias use the same board minimum.
        var viaDoc = ECADDocument()
        let u = part("U1", pad: smd())
        viaDoc.components = [u]
        viaDoc.placements[u.id] = .init(position: .init(x: 10, y: 10))
        viaDoc.vias = [.init(anchor: PinReference(u.id, "1"), position: .init(x: 20, y: 20),
                             diameter: 0.6, drill: 0.4)]
        issues = ECADBoardChecks.check(try ECADResolver.resolve(viaDoc))
        rings = issues.filter { $0.kind == .annularRing }
        XCTAssertEqual(rings.count, 1)
        XCTAssertTrue(rings[0].id.hasPrefix("via:"))
        XCTAssertTrue(rings[0].message.contains("Via annular ring 0.10 mm is below the 0.15 mm minimum."), rings[0].message)
        XCTAssertEqual(rings[0].position, .init(x: 20, y: 20))
        viaDoc.board.minAnnularRing = 0.1
        XCTAssertFalse(ECADBoardChecks.check(try ECADResolver.resolve(viaDoc)).contains { $0.kind == .annularRing })
    }

    func testViaClearanceIncludesHoleSpacing() throws {
        var d = ECADDocument()
        d.board.clearance = 0.1
        d.board.holeClearance = 1.0
        let h = part("H1", holes: [.init(position: .init(x: 0, y: 0), diameter: 1.0)])
        let u = part("U1", pad: smd())
        d.components = [h, u]
        d.placements = [h.id: .init(position: .init(x: 20, y: 20)), u.id: .init(position: .init(x: 5, y: 5))]
        let anchor = PinReference(u.id, "1")
        let snapshot = try ECADResolver.resolve(d)

        // At 1.2 mm the copper gap is 0.3 mm (clear) but the drill gap is 0.5 mm (too close).
        XCTAssertFalse(ECADRouter.viaIsClear(.init(anchor: anchor, position: .init(x: 21.2, y: 20)), snapshot: snapshot))
        XCTAssertTrue(ECADRouter.viaIsClear(.init(anchor: anchor, position: .init(x: 21.8, y: 20)), snapshot: snapshot))

        // Lowering the hole clearance admits the closer via.
        d.board.holeClearance = 0.25
        XCTAssertTrue(ECADRouter.viaIsClear(.init(anchor: anchor, position: .init(x: 21.2, y: 20)),
                                            snapshot: try ECADResolver.resolve(d)))
    }

    func testAutorouterRejectsClassViaBelowAnnularRingMinimum() throws {
        var d = ECADDocument()
        let a = part("A", pad: smd(width: 1, height: 1))
        let b = part("B", pad: smd(width: 1, height: 1))
        d.components = [a, b]
        d.placements = [a.id: .init(position: .init(x: 10, y: 15)),
                        b.id: .init(position: .init(x: 30, y: 15))]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        d.labels = [.init(name: "SIG", endpoint: .pin(pa))]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        // 0.14 mm annular ring is below the default 0.15 mm board minimum.
        d.board.netClasses = [.init(name: "Thin", patterns: ["SIG"], clearance: 0.25, traceWidth: 0.4,
                                    viaDiameter: 0.7, viaDrill: 0.42, priority: 1)]
        let snapshot = try ECADResolver.resolve(d)
        let result = ECADAutorouter.route(snapshot, options: .init(cellSize: 0.5))
        XCTAssertEqual(result.routed, 0)
        XCTAssertEqual(result.addedTraces, 0)
        XCTAssertEqual(result.addedVias, 0)
        XCTAssertEqual(result.document, snapshot.document)
        let failure = try XCTUnwrap(result.failures.first)
        XCTAssertEqual(failure.net, "SIG")
        XCTAssertTrue(failure.reason.contains("annular ring"), failure.reason)
    }

    func testAutorouterRespectsHoleClearanceWhenPlacingVias() throws {
        var d = ECADDocument()
        let a = part("A", pad: smd(width: 1, height: 1))
        let b = part("B", pad: smd(width: 1, height: 1))
        let h = part("H1", holes: [.init(position: .init(x: 0, y: 0), diameter: 2.0)])
        d.components = [a, b, h]
        d.placements = [a.id: .init(position: .init(x: 10, y: 15)),
                        b.id: .init(position: .init(x: 30, y: 15), bottom: true),
                        h.id: .init(position: .init(x: 20, y: 15))]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        d.labels = [.init(name: "SIG", endpoint: .pin(pa))]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]

        // With the default rules the route succeeds with a via away from the hole.
        var snapshot = try ECADResolver.resolve(d)
        var result = ECADAutorouter.route(snapshot, options: .init(cellSize: 0.5))
        XCTAssertEqual(result.routed, 1, "\(result.failures)")
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertGreaterThanOrEqual(result.addedVias, 1)
        var resolved = try ECADResolver.resolve(result.document)
        XCTAssertTrue(resolved.airwires.isEmpty)
        let issues = ECADBoardChecks.check(resolved)
        XCTAssertTrue(issues.isEmpty, "\(issues.map(\.message))")

        // A hole clearance wider than the board rules out every via cell, so the
        // bottom-side target cannot be reached.
        d.board.holeClearance = 100
        snapshot = try ECADResolver.resolve(d)
        result = ECADAutorouter.route(snapshot, options: .init(cellSize: 0.5))
        XCTAssertEqual(result.routed, 0)
        XCTAssertEqual(result.addedVias, 0)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertEqual(result.failures.first?.reason, "No clearance-safe path found.")
    }

    func testIssueKindsSeverityAndTextReport() throws {
        var d = ECADDocument()
        let a = part("U1", pad: smd(width: 1, height: 1), needsReview: true)
        let b = part("U2", pad: smd(width: 1, height: 1))
        d.components = [a, b]
        d.placements = [a.id: .init(position: .init(x: 10, y: 10)),
                        b.id: .init(position: .init(x: 12, y: 10))]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        let issues = ECADBoardChecks.check(try ECADResolver.resolve(d))

        let review = try XCTUnwrap(issues.first { $0.kind == .footprintReview })
        XCTAssertEqual(review.severity, .warning)
        let unrouted = try XCTUnwrap(issues.first { $0.kind == .unrouted })
        XCTAssertEqual(unrouted.severity, .error)
        XCTAssertEqual(issues.count, 2)

        let report = ECADBoardChecks.report(issues)
        XCTAssertTrue(report.contains("2 issues (1 error, 1 warning)"), report)
        XCTAssertTrue(report.contains("- [footprintReview] Verify the generic footprint for U1."), report)
        XCTAssertTrue(report.contains("- [unrouted] Unrouted connection."), report)
        XCTAssertEqual(ECADBoardChecks.report([]), "Design rule checks: no issues.")
    }
}
