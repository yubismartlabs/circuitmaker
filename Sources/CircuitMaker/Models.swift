import Foundation

enum PartKind: String, Codable, CaseIterable, Identifiable {
    case uno, led, resistor, button, relay, buzzer, pot, rgb, breadboard, power, ground, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .uno: return "Arduino Uno"
        case .led: return "LED"
        case .resistor: return "Resistor"
        case .button: return "Push button"
        case .relay: return "Relay module"
        case .buzzer: return "Buzzer"
        case .pot: return "Potentiometer"
        case .rgb: return "RGB LED"
        case .breadboard: return "Breadboard"
        case .power: return "Power"
        case .ground: return "Ground"
        case .custom: return "Custom component"
        }
    }
    var pins: [String] {
        switch self {
        case .uno: return (0..<14).map { "D\($0)" } + (0..<6).map { "A\($0)" } + ["5V", "3V3", "GND", "RESET", "VIN", "AREF"]
        case .led, .resistor, .button, .buzzer: return ["1", "2"]
        case .rgb: return ["R", "G", "B", "COM"]
        case .pot: return ["VCC", "SIG", "GND"]
        case .relay: return ["VCC", "GND", "IN", "COM", "NO", "NC"]
        case .power: return ["+"]
        case .ground: return ["GND"]
        case .breadboard, .custom: return []
        }
    }
    var defaultValue: Double {
        switch self {
        case .resistor: return 220
        case .pot: return 50
        case .power: return 5
        default: return 0
        }
    }

    /// Built-in parts whose behavior is implemented by the simulation bridge.
    /// `.breadboard` is wiring topology rather than an electrical component, and
    /// `.custom` depends on the component's script or SPICE model.
    var supportsSimulation: Bool { self != .custom }
    var isSimulatedComponent: Bool { self != .custom && self != .breadboard }
}

struct Part: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var kind: PartKind
    var x: Double
    var y: Double
    var rotation: Double = 0
    var value: Double = 0
    var pressed = false
    var inverted = false
    var reference: String? = nil
    var component: ComponentReference? = nil
    // Resolved from the local library when a project is opened.
    var definition: ComponentDefinition? = nil
    var schematic = false
    enum CodingKeys: String, CodingKey {
        case id, kind, x, y, rotation, value, pressed, inverted, component, reference
    }
    var pins: [String] { kind == .custom ? definition?.pins.map(\.number) ?? [] : kind.pins }
    var title: String { definition?.name ?? kind.title }

    /// Custom components are simulated only when they provide a behavior script
    /// or a SPICE model. Built-in parts are supported by the bridge directly.
    var supportsSimulation: Bool {
        kind == .custom ? (definition?.supportsSimulation ?? false) : kind.supportsSimulation
    }
    var isSimulatedComponent: Bool {
        if kind == .custom { return supportsSimulation }
        return kind.isSimulatedComponent
    }

    init(_ kind: PartKind, x: Double, y: Double) {
        self.kind = kind; self.x = x; self.y = y; self.value = kind.defaultValue
    }
    func endpoint(_ pin: String) -> String { "\(id):\(pin)" }
}
struct Wire: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var from: String
    var to: String
    var color: String
    // Nil uses automatic routing. Stored points are in canvas coordinates.
    var waypoints: [WirePoint]? = nil
}
struct WirePoint: Codable, Equatable {
    var x: Double
    var y: Double
    init(_ point: CGPoint) { x = point.x; y = point.y }
    var point: CGPoint { CGPoint(x: x, y: y) }
}
struct WireReconnect {
    var id: String
    var start: Bool
}
struct NetLabel: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var endpoint: String
    var name: String
}
/// Result of checking whether a circuit contains components the simulator can run.
enum SimulationEligibility: Equatable {
    case available
    case empty
    case unsupported([String])

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .available:
            return ""
        case .empty:
            return "Add a component to the circuit to enable simulation."
        case .unsupported(let names):
            return "Simulation is not available for \(names.joined(separator: ", ")). Add a simulation script or SPICE model to simulate this component."
        }
    }
}

struct Circuit: Codable, Equatable {
    var version = 1
    var board = "arduino:avr:uno"
    var parts: [Part] = []
    var wires: [Wire] = []
    var pcb: PCBLayout? = nil
    var netLabels: [NetLabel]? = nil

    /// Simulation is offered only for circuits with at least one simulated part
    /// and no component that lacks a simulation model.
    var simulationEligibility: SimulationEligibility {
        var unsupported: [String] = []
        var simulatedCount = 0
        for part in parts where part.kind != .breadboard {
            guard part.supportsSimulation else {
                let name = part.title
                if !unsupported.contains(name) { unsupported.append(name) }
                continue
            }
            simulatedCount += 1
        }
        if !unsupported.isEmpty { return .unsupported(unsupported) }
        return simulatedCount > 0 ? .available : .empty
    }
    var canSimulate: Bool { simulationEligibility.isAvailable }
    var designators: [String: String] {
        func prefix(_ kind: PartKind) -> String {
            switch kind {
            case .uno, .custom: return "U"
            case .resistor: return "R"
            case .led, .rgb: return "D"
            case .button: return "SW"
            case .relay: return "K"
            case .buzzer: return "BZ"
            case .pot: return "RV"
            default: return ""
            }
        }
        var result: [String: String] = [:]
        var used = Set(parts.compactMap(\.reference))
        for part in parts {
            if let ref = part.reference { result[part.id] = ref; continue }
            let p = prefix(part.kind)
            guard !p.isEmpty else { continue }
            var n = 1
            while used.contains(p + String(n)) { n += 1 }
            let ref = p + String(n)
            used.insert(ref); result[part.id] = ref
        }
        return result
    }
    static func example() -> Circuit {
        let uno = Part(.uno, x: 210, y: 180)
        let resistor = Part(.resistor, x: 475, y: 130)
        let led = Part(.led, x: 620, y: 230)
        return Circuit(parts: [uno, resistor, led], wires: [
            Wire(from: uno.endpoint("D13"), to: resistor.endpoint("1"), color: "orange"),
            Wire(from: resistor.endpoint("2"), to: led.endpoint("1"), color: "red"),
            Wire(from: led.endpoint("2"), to: uno.endpoint("GND"), color: "black")
        ])
    }
}

/// Default state for a newly created project: no parts, no wires and an empty sketch.
enum BlankProject {
    static let fileName = "Untitled.ino"
    static let files = [fileName: ""]
    static let circuit = Circuit()
}

extension ComponentDefinition {
    /// The simulator can run a custom component when it has either a behavior
    /// script or a SPICE binding. Imported footprints without either are inert.
    var supportsSimulation: Bool {
        if spice != nil { return true }
        return !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum Example: String, CaseIterable, Identifiable {
    case blink = "Blink", button = "Button LED", rgb = "RGB cycle", pot = "Potentiometer", relay = "Relay", buzzer = "Buzzer"
    var id: String { rawValue }
    var subtitle: String {
        switch self {
        case .blink: return "Blink the built-in LED through a resistor."
        case .button: return "Read a push button and switch an LED."
        case .rgb: return "Cycle red, green and blue channels."
        case .pot: return "Read a potentiometer and dim an LED."
        case .relay: return "Drive a relay module from a digital pin."
        case .buzzer: return "Play a tone on a piezo buzzer."
        }
    }
    var icon: String {
        switch self {
        case .blink: return "lightbulb"
        case .button: return "button.programmable"
        case .rgb: return "circle.hexagongrid.fill"
        case .pot: return "dial.medium"
        case .relay: return "switch.2"
        case .buzzer: return "speaker.wave.2"
        }
    }
    var code: String {
        switch self {
        case .blink: return """
        void setup() {
          pinMode(13, OUTPUT);
        }

        void loop() {
          digitalWrite(13, HIGH);
          delay(1000);
          digitalWrite(13, LOW);
          delay(1000);
        }

        """
        case .button: return """
        void setup() {
          pinMode(2, INPUT_PULLUP);
          pinMode(13, OUTPUT);
        }

        void loop() {
          digitalWrite(13, digitalRead(2) == LOW ? HIGH : LOW);
        }

        """
        case .rgb: return """
        void setup() {
          pinMode(9, OUTPUT);
          pinMode(10, OUTPUT);
          pinMode(11, OUTPUT);
        }

        void loop() {
          analogWrite(9, 255); analogWrite(10, 0); analogWrite(11, 0);
          delay(1000);
          analogWrite(9, 0); analogWrite(10, 255); analogWrite(11, 0);
          delay(1000);
          analogWrite(9, 0); analogWrite(10, 0); analogWrite(11, 255);
          delay(1000);
        }

        """
        case .pot: return """
        void setup() {
          pinMode(9, OUTPUT);
          Serial.begin(9600);
        }

        void loop() {
          int value = analogRead(A0);
          analogWrite(9, value / 4);
          Serial.println(value);
          delay(50);
        }

        """
        case .relay: return """
        void setup() {
          pinMode(7, OUTPUT);
        }

        void loop() {
          digitalWrite(7, HIGH);
          delay(1000);
          digitalWrite(7, LOW);
          delay(1000);
        }

        """
        case .buzzer: return """
        void setup() {}

        void loop() {
          tone(8, 1000, 200);
          delay(1000);
        }

        """
        }
    }
    var circuit: Circuit {
        if self == .blink { return .example() }
        let uno = Part(.uno, x: 200, y: 190)
        var parts = [uno]
        var wires: [Wire] = []
        func connect(_ a: String, _ b: String, _ color: String = "orange") {
            wires.append(Wire(from: a, to: b, color: color))
        }
        switch self {
        case .button:
            let b = Part(.button, x: 470, y: 160), l = Part(.led, x: 610, y: 270)
            let r = Part(.resistor, x: 470, y: 270)
            parts += [b, r, l]
            connect(uno.endpoint("D2"), b.endpoint("1")); connect(b.endpoint("2"), uno.endpoint("GND"), "black")
            connect(uno.endpoint("D13"), r.endpoint("1")); connect(r.endpoint("2"), l.endpoint("1"))
            connect(l.endpoint("2"), uno.endpoint("GND"), "black")
        case .rgb:
            let l = Part(.rgb, x: 580, y: 190)
            parts.append(l)
            for (pin, channel, y) in [("D9","R",100.0),("D10","G",190.0),("D11","B",280.0)] {
                let r = Part(.resistor, x: 420, y: y); parts.append(r)
                connect(uno.endpoint(pin), r.endpoint("1")); connect(r.endpoint("2"), l.endpoint(channel))
            }
            connect(l.endpoint("COM"), uno.endpoint("GND"), "black")
        case .pot:
            let p = Part(.pot, x: 480, y: 100), r = Part(.resistor, x: 470, y: 280), l = Part(.led, x: 620, y: 280)
            parts += [p,r,l]
            connect(uno.endpoint("5V"), p.endpoint("VCC"), "red"); connect(p.endpoint("GND"), uno.endpoint("GND"), "black")
            connect(p.endpoint("SIG"), uno.endpoint("A0")); connect(uno.endpoint("D9"), r.endpoint("1"))
            connect(r.endpoint("2"), l.endpoint("1")); connect(l.endpoint("2"), uno.endpoint("GND"), "black")
        case .relay:
            let r = Part(.relay, x: 490, y: 180); parts.append(r)
            connect(uno.endpoint("5V"), r.endpoint("VCC"), "red"); connect(uno.endpoint("GND"), r.endpoint("GND"), "black")
            connect(uno.endpoint("D7"), r.endpoint("IN"))
        case .buzzer:
            let b = Part(.buzzer, x: 490, y: 180); parts.append(b)
            connect(uno.endpoint("D8"), b.endpoint("1")); connect(b.endpoint("2"), uno.endpoint("GND"), "black")
        case .blink: break
        }
        return Circuit(parts: parts, wires: wires)
    }
}
