import Foundation
import JavaScriptCore

// This entry point runs in a child process. JavaScriptCore receives no native
// objects or file/network APIs from the application.
enum SimulationHost {
    static func run() {
        var context: JSContext?
        var bridge: JSValue?
        var exception: String?
        var spicePath = ""
        var definitions: [String: ComponentDefinition] = [:]
        var lastSpiceInputs = ""
        var spiceWarnings: [String] = []
        func readDefinitions(_ doc: [String: Any]) {
            definitions = [:]
            for part in doc["parts"] as? [[String: Any]] ?? [] {
                guard let id = part["id"] as? String, let raw = part["definition"] as? [String: Any],
                      let data = try? JSONSerialization.data(withJSONObject: raw),
                      let def = try? JSONDecoder().decode(ComponentDefinition.self, from: data),
                      def.spice != nil else { continue }
                definitions[id] = def
            }
        }
        func call(_ method: String, _ args: [Any] = []) throws -> JSValue? {
            exception = nil
            let value = bridge?.invokeMethod(method, withArguments: args)
            if let exception { throw ToolError.message(exception) }
            return value
        }
        func json(_ object: Any) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        }
        func handle(_ request: [String: Any]) throws -> Any {
            switch request["command"] as? String {
            case "start":
                guard let url = Bundle.module.url(forResource: "avr-bridge", withExtension: "js"),
                      let source = try? String(contentsOf: url, encoding: .utf8),
                      let ctx = JSContext(), let doc = request["circuit"] as? [String: Any],
                      let hex = request["hex"] as? String else { throw ToolError.message("AVR runtime is missing.") }
                ctx.exceptionHandler = { _, value in exception = value?.toString() }
                exception = nil
                ctx.evaluateScript(source)
                if let exception { throw ToolError.message(exception) }
                context = ctx; bridge = ctx.objectForKeyedSubscript("AVRBridge")
                guard bridge != nil else { throw ToolError.message("AVR bridge could not be loaded.") }
                spicePath = request["spicePath"] as? String ?? ""
                lastSpiceInputs = ""; spiceWarnings = []; readDefinitions(doc)
                _ = try call("start", [hex, try json(doc)])
                return [:] as [String: String]
            case "step":
                guard context != nil else { throw ToolError.message("Simulation is not initialized.") }
                if let doc = request["circuit"] as? [String: Any] {
                    readDefinitions(doc)
                    _ = try call("updateCircuit", [try json(doc)])
                    lastSpiceInputs = ""
                }
                guard let text = try call("step", [640000])?.toString(),
                      var frame = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                    throw ToolError.message("AVR execution failed.")
                }
                if !definitions.isEmpty, let inputs = try call("spiceInputs")?.toString(), inputs != lastSpiceInputs {
                    lastSpiceInputs = inputs; spiceWarnings = []
                    var drives: [String: Double] = [:]
                    if let values = try JSONSerialization.jsonObject(with: Data(inputs.utf8)) as? [String: [String: Double]] {
                        for (id, def) in definitions {
                            guard let binding = def.spice, let voltages = values[id] else { continue }
                            do {
                                let result = try SpiceWorker.solve(binding, voltages: voltages, executable: spicePath)
                                for (pin, value) in result { drives[id + ":" + pin] = value }
                            } catch { spiceWarnings.append(def.name + ": " + error.localizedDescription) }
                        }
                    }
                    _ = try call("setSpiceOutputs", [try json(drives)])
                } else if definitions.isEmpty && !lastSpiceInputs.isEmpty {
                    lastSpiceInputs = ""; spiceWarnings = []
                    _ = try call("setSpiceOutputs", ["{}"])
                }
                frame["warnings"] = (frame["warnings"] as? [String] ?? []) + spiceWarnings
                return frame
            case "serial":
                _ = try call("sendSerial", [request["text"] as? String ?? ""])
                return [:] as [String: String]
            default: throw ToolError.message("Unknown simulation command.")
            }
        }
        while let line = readLine() {
            autoreleasepool {
                let response: [String: Any]
                do {
                    guard let request = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                        throw ToolError.message("Invalid simulation request.")
                    }
                    response = ["result": try handle(request)]
                } catch { response = ["error": error.localizedDescription] }
                if let data = try? JSONSerialization.data(withJSONObject: response) {
                    FileHandle.standardOutput.write(data)
                    FileHandle.standardOutput.write(Data([10]))
                }
            }
        }
    }
}
