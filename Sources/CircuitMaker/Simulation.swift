import Foundation
import JavaScriptCore
import AVFoundation

struct SimulationFrame: Decodable {
    var brightness: [String: Double]
    var tones: [String: Double]
    var serial: String
    var warnings: [String]
    var cycles: Double
}

// The simulation runs in a disposable process so a nonterminating component
// script cannot block the interface or the main simulation queue.
final class SimulationWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "CircuitMaker.SimulationClient")
    private var host: Process?
    private var input: FileHandle?
    private var output: FileHandle?

    private func document(_ circuit: Circuit) throws -> [String: Any] {
        let data = try JSONEncoder().encode(circuit)
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var parts = object["parts"] as? [[String: Any]] else {
            throw ToolError.message("Invalid circuit document.")
        }
        for i in parts.indices {
            if let part = circuit.parts.first(where: { $0.id == parts[i]["id"] as? String }),
               let definition = part.definition {
                parts[i]["definition"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(definition))
            }
        }
        object["parts"] = parts
        return object
    }
    private func launch() throws {
        let bundled = Bundle.main.executableURL
        let bundle = Bundle.module.bundleURL
        let candidates = [bundled, bundle.deletingLastPathComponent().appendingPathComponent("CircuitMaker"),
                          bundle.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("CircuitMaker"),
                          URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/debug/CircuitMaker")]
        guard let executable = candidates.compactMap({ $0 }).first(where: {
            $0.lastPathComponent == "CircuitMaker" && FileManager.default.isExecutableFile(atPath: $0.path)
        }) else {
            throw ToolError.message("Simulation executable is unavailable.")
        }
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = executable; process.arguments = ["--simulation-host"]
        process.standardInput = stdin; process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        host = process; input = stdin.fileHandleForWriting; output = stdout.fileHandleForReading
    }
    private func close() {
        try? input?.close()
        if let host, host.isRunning { host.terminate() }
        host = nil; input = nil; output = nil
    }
    private func request(_ message: [String: Any]) throws -> Data {
        guard let input, let output, host?.isRunning == true else {
            throw ToolError.message("Simulation process has stopped. Run the sketch again.")
        }
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(10)
        try input.write(contentsOf: data)
        let semaphore = DispatchSemaphore(value: 0)
        let result = ResponseBuffer()
        DispatchQueue.global(qos: .userInitiated).async {
            var line = Data()
            while line.count < 4_000_000 {
                let chunk = output.availableData
                guard !chunk.isEmpty else { break }
                if let newline = chunk.firstIndex(of: 10) {
                    line.append(chunk[..<newline]); break
                }
                line.append(chunk)
            }
            result.data = line
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + 4) == .success else {
            if let host, host.isRunning { kill(host.processIdentifier, SIGKILL) }
            close()
            throw ToolError.message("Simulation timed out. Check the component behavior script or SPICE model.")
        }
        guard let response = try JSONSerialization.jsonObject(with: result.data) as? [String: Any] else {
            close(); throw ToolError.message("Simulation process returned an invalid response.")
        }
        if let error = response["error"] as? String { throw ToolError.message(error) }
        return try JSONSerialization.data(withJSONObject: response["result"] ?? [:])
    }
    func start(hex: String, circuit: Circuit) async throws {
        guard circuit.canSimulate else {
            throw ToolError.message(circuit.simulationEligibility.message)
        }
        let doc = try document(circuit)
        let spicePath = SpiceWorker.executable?.path ?? ""
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    self.close(); try self.launch()
                    _ = try self.request(["command": "start", "hex": hex, "circuit": doc, "spicePath": spicePath])
                    continuation.resume()
                } catch { self.close(); continuation.resume(throwing: error) }
            }
        }
    }
    func step(circuit: Circuit?) async throws -> SimulationFrame {
        let doc = try circuit.map(document)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    var message: [String: Any] = ["command": "step"]
                    if let doc { message["circuit"] = doc }
                    let data = try self.request(message)
                    continuation.resume(returning: try JSONDecoder().decode(SimulationFrame.self, from: data))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    func send(_ text: String) {
        queue.async { _ = try? self.request(["command": "serial", "text": text]) }
    }
    func stop() { queue.async { self.close() } }
}
private final class ResponseBuffer: @unchecked Sendable { var data = Data() }

// Generates a quiet square wave for an energized buzzer.
private final class OscillatorState: @unchecked Sendable {
    private let lock = NSLock()
    private var hz = 0.0
    private var phase = 0.0
    func set(_ value: Double) { lock.lock(); hz = value; lock.unlock() }
    func render(_ count: Int, _ buffers: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        lock.lock(); let frequency = hz; lock.unlock()
        let list = UnsafeMutableAudioBufferListPointer(buffers)
        let data = list[0].mData?.assumingMemoryBound(to: Float.self)
        let step = frequency / 44100
        for i in 0..<count {
            data?[i] = frequency > 0 ? (phase < 0.5 ? 0.07 : -0.07) : 0
            phase += step
            if phase >= 1 { phase -= floor(phase) }
        }
        return noErr
    }
}
@MainActor final class BuzzerAudio {
    private var engine: AVAudioEngine?
    private var oscillator: AVAudioSourceNode?
    private let state = OscillatorState()
    func set(_ hz: Double) {
        state.set(hz)
        guard hz > 0 else { engine?.pause(); return }
        if engine == nil {
            let engine = AVAudioEngine()
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            let state = self.state
            let node = AVAudioSourceNode(format: format) { _, _, count, buffers in
                state.render(Int(count), buffers)
            }
            engine.attach(node); engine.connect(node, to: engine.mainMixerNode, format: format)
            self.engine = engine; oscillator = node
        }
        if engine?.isRunning == false { try? engine?.start() }
    }
}
