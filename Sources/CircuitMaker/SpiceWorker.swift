import Foundation

// ngspice is launched as a separate process with a generated DC deck. Imported
// models may contain device statements and a small, explicit directive subset.
enum SpiceWorker {
    static var executable: URL? {
        let candidates = [UserDefaults.standard.string(forKey: "ngspicePath") ?? "",
                          "/opt/homebrew/bin/ngspice", "/usr/local/bin/ngspice", "/usr/bin/ngspice"]
        return candidates.first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }
    static func validate(_ binding: SpiceBinding, pins: Set<String>) throws {
        let identifier = #"^[A-Za-z_][A-Za-z0-9_]*$"#
        func valid(_ s: String) -> Bool { s.range(of: identifier, options: .regularExpression) != nil }
        guard valid(binding.subcircuit), binding.source.utf8.count <= 128_000,
              !binding.terminals.isEmpty, binding.terminals.values.allSatisfy({ pins.contains($0) }) else {
            throw ComponentError.invalid("Invalid SPICE subcircuit or terminal mapping.")
        }
        var declared: [String] = [], depth = 0
        for raw in binding.source.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("*") { continue }
            guard !line.unicodeScalars.contains(where: { [59, 36, 92, 96, 34, 39].contains(Int($0.value)) }),
                  !line.contains("\0"), line.utf8.count <= 4096 else {
                throw ComponentError.invalid("Unsupported SPICE syntax.")
            }
            let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard let first = tokens.first else { continue }
            let command = first.lowercased()
            if command == ".subckt" {
                guard depth == 0, tokens.count >= 3, tokens[1].lowercased() == binding.subcircuit.lowercased() else {
                    throw ComponentError.invalid("Use one named .subckt definition.")
                }
                declared = Array(tokens.dropFirst(2)); depth = 1
            } else if command == ".ends" {
                guard depth == 1 else { throw ComponentError.invalid("Unexpected .ends.") }; depth = 2
            } else if command.hasPrefix(".") {
                guard depth == 1, [".model", ".param"].contains(command) else {
                    throw ComponentError.invalid("SPICE directive \(command) is not allowed.")
                }
            } else {
                guard depth == 1, let c = command.first, "rcldqmjegfhb x+".filter({ $0 != " " }).contains(c) else {
                    throw ComponentError.invalid("Unsupported SPICE statement.")
                }
            }
        }
        guard depth == 2, Set(declared).count == declared.count, declared.allSatisfy(valid),
              Set(declared) == Set(binding.terminals.keys) else {
            throw ComponentError.invalid("Map every declared .subckt terminal exactly once.")
        }
    }
    static func solve(_ binding: SpiceBinding, voltages: [String: Double], executable: String) throws -> [String: Double] {
        guard !executable.isEmpty, FileManager.default.isExecutableFile(atPath: executable) else {
            throw ComponentError.invalid("Select an ngspice executable in Settings → Component Simulation.")
        }
        try validate(binding, pins: Set(voltages.keys))
        let header = binding.source.components(separatedBy: .newlines).first {
            $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix(".subckt ")
        } ?? ""
        let terminals = header.split(whereSeparator: { $0.isWhitespace }).dropFirst(2).map(String.init)
        let nodes = terminals.indices.map { "n\($0 + 1)" }
        var deck = ["CircuitMaker DC operating point", binding.source,
                    "Xcomponent " + nodes.joined(separator: " ") + " " + binding.subcircuit]
        for (i, terminal) in terminals.enumerated() {
            guard let pin = binding.terminals[terminal], let voltage = voltages[pin], voltage.isFinite else { continue }
            deck += ["Vsrc\(i) src\(i) 0 \(min(5, max(0, voltage)))", "Rsrc\(i) src\(i) \(nodes[i]) 1000"]
        }
        deck += [".control", "set noaskquit", "op", "print " + nodes.map { "v(" + $0 + ")" }.joined(separator: " "), "quit", ".endc", ".end", ""]
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("model.cir"), output = dir.appendingPathComponent("output.txt")
        try deck.joined(separator: "\n").write(to: input, atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        // Disable user startup files and run only the generated deck.
        process.arguments = ["-n", "-b", input.path]
        process.currentDirectoryURL = dir
        process.standardOutput = handle; process.standardError = handle
        try process.run()
        let deadline = Date().addingTimeInterval(1.5)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL); process.waitUntilExit()
            throw ComponentError.invalid("ngspice timed out.")
        }
        process.waitUntilExit()
        let attributes = try FileManager.default.attributesOfItem(atPath: output.path)
        guard (attributes[.size] as? NSNumber)?.intValue ?? 0 < 2_000_000 else {
            throw ComponentError.invalid("ngspice output exceeded the limit.")
        }
        let text = try String(contentsOf: output, encoding: .utf8)
        guard process.terminationStatus == 0 else { throw ComponentError.invalid("ngspice failed: " + String(text.suffix(500))) }
        var result: [String: Double] = [:]
        for line in text.components(separatedBy: .newlines) {
            let fields = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard fields.count >= 3, fields[1] == "=", let value = Double(fields[2]), value.isFinite else { continue }
            let node = fields[0].lowercased().replacingOccurrences(of: "v(", with: "").replacingOccurrences(of: ")", with: "")
            if let i = nodes.firstIndex(of: node), let pin = binding.terminals[terminals[i]] {
                result[pin] = min(5, max(0, value))
            }
        }
        guard result.count == terminals.count else {
            throw ComponentError.invalid("ngspice did not produce a complete DC operating point. Check the model.")
        }
        return result
    }
}
