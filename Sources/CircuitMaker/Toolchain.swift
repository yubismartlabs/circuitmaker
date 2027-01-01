import Foundation
import CryptoKit

enum ToolError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let s) = self { return s }; return nil }
}

struct InstallUpdate: Sendable {
    var stage: String
    var detail: String
    var fraction: Double? = nil
    var log: String? = nil
}

final class InstallControl: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var process: Process?
    func cancel() {
        lock.lock()
        cancelled = true
        if let process, process.isRunning { process.terminate() }
        lock.unlock()
    }
    func check() throws {
        lock.lock(); let stopped = cancelled; lock.unlock()
        if stopped { throw CancellationError() }
    }
    func attach(_ process: Process?) {
        lock.lock()
        self.process = process
        if cancelled, let process, process.isRunning { process.terminate() }
        lock.unlock()
    }
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let stage: String
    let report: @Sendable (InstallUpdate) -> Void
    private var lastPercent = -1
    init(stage: String, report: @escaping @Sendable (InstallUpdate) -> Void) {
        self.stage = stage; self.report = report
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let fraction = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : nil
        let percent = fraction.map { Int($0 * 100) } ?? Int(totalBytesWritten / 262144)
        guard percent != lastPercent else { return }
        lastPercent = percent
        let bytes = ByteCountFormatter.string(fromByteCount: totalBytesWritten, countStyle: .file)
        let total = totalBytesExpectedToWrite > 0
            ? " of " + ByteCountFormatter.string(fromByteCount: totalBytesExpectedToWrite, countStyle: .file) : ""
        report(InstallUpdate(stage: stage, detail: bytes + total, fraction: fraction))
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
}

struct Toolchain {
    static let version = "1.2.2"
    static var home: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CircuitMaker/Toolchain", isDirectory: true)
    }
    static var cli: URL { home.appendingPathComponent("bin/arduino-cli") }
    static var config: URL { home.appendingPathComponent("arduino-cli.yaml") }
    static var readyMarker: URL { home.appendingPathComponent("ready-avr-1.8.6") }
    static var legacyMarker: URL { home.appendingPathComponent("ready-1.2.2-avr-1.8.6") }
    static var installed: Bool {
        FileManager.default.isExecutableFile(atPath: cli.path) &&
        (FileManager.default.fileExists(atPath: readyMarker.path) ||
         FileManager.default.fileExists(atPath: legacyMarker.path))
    }

    // From the official v1.2.2 release's 1.2.2-checksums.txt.
    // Keeping the hashes here also removes a second network dependency.
    static func releaseAsset(arm: Bool) -> (name: String, id: Int, sha256: String) {
        if arm {
            return ("arduino-cli_1.2.2_macOS_ARM64.tar.gz", 248447745,
                    "bf7a6ee89b63ee95f708c20bcb60fdb81037da1319269187ee100528f5ad1bd1")
        }
        return ("arduino-cli_1.2.2_macOS_64bit.tar.gz", 248447755,
                "fb3c019eb01fcaba46e12c0dfd00386f9bdb44a83f83a3d810a3bc303cc3e5dd")
    }

    static func run(_ executable: URL, _ arguments: [String], control: InstallControl? = nil,
                    onOutput: ((String) -> Void)? = nil) throws -> String {
        try control?.check()
        let process = Process(), pipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        control?.attach(process)
        defer { control?.attach(nil) }
        var data = Data()
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            if data.count < 4_000_000 { data.append(chunk) }
            onOutput?(String(decoding: chunk, as: UTF8.self))
        }
        process.waitUntilExit()
        try control?.check()
        let output = String(decoding: data, as: UTF8.self)
        if process.terminationStatus != 0 { throw ToolError.message(output.isEmpty ? "Process failed." : output) }
        return output
    }
    static func command(_ args: [String]) throws -> String {
        try run(cli, ["--config-file", config.path] + args)
    }
    static func install(existingCLI: URL? = nil, control: InstallControl, report: @escaping @Sendable (InstallUpdate) -> Void) async throws -> String {
        try control.check()
        report(InstallUpdate(stage: "Preparing", detail: "Checking toolchain directory"))
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let binary = temp.appendingPathComponent("arduino-cli")
        if let existingCLI {
            report(InstallUpdate(stage: "Preparing CLI", detail: "Copying the selected executable"))
            try fm.copyItem(at: existingCLI, to: binary)
        } else {
            #if arch(arm64)
            let asset = releaseAsset(arm: true)
            #else
            let asset = releaseAsset(arm: false)
            #endif
            let api = "https://api.github.com/repos/arduino/arduino-cli/releases/assets/\(asset.id)"
            let direct = "https://github.com/arduino/arduino-cli/releases/download/v\(version)/\(asset.name)"
            let settings = URLSessionConfiguration.ephemeral
            settings.timeoutIntervalForRequest = 180
            settings.timeoutIntervalForResource = 1200
            settings.waitsForConnectivity = true
            let session = URLSession(configuration: settings)
            defer { session.invalidateAndCancel() }
            var archiveData: Data?
            var lastError: Error?
            for (index, address) in [api, direct, api].enumerated() {
                try control.check()
                try Task.checkCancellation()
                report(InstallUpdate(stage: "Downloading Arduino CLI", detail: "Attempt \(index + 1) of 3 · \(asset.name)"))
                do {
                    var url = URLComponents(string: address)!
                    url.queryItems = [URLQueryItem(name: "circuitmaker", value: UUID().uuidString)]
                    var request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData)
                    request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
                    request.setValue("CircuitMaker", forHTTPHeaderField: "User-Agent")
                    let delegate = DownloadProgress(stage: "Downloading Arduino CLI", report: report)
                    let (location, response) = try await session.download(for: request, delegate: delegate)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        throw ToolError.message("GitHub returned HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0).")
                    }
                    let data = try Data(contentsOf: location)
                    let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    guard hash == asset.sha256 else { throw ToolError.message("CLI SHA-256 verification failed.") }
                    archiveData = data
                    break
                } catch {
                    if Task.isCancelled || error is CancellationError { throw CancellationError() }
                    lastError = error
                    if index < 2 { try await Task.sleep(nanoseconds: UInt64(index + 1) * 1_000_000_000) }
                }
            }
            guard let archiveData else {
                throw ToolError.message("Could not download the verified Arduino CLI. \(lastError?.localizedDescription ?? "") Try again or choose an existing CLI in Settings.")
            }
            let tar = temp.appendingPathComponent(asset.name)
            try archiveData.write(to: tar)
            try control.check()
            report(InstallUpdate(stage: "Installing Arduino CLI", detail: "Extracting the verified archive"))
            _ = try run(URL(fileURLWithPath: "/usr/bin/tar"), ["-xzf", tar.path, "-C", temp.path, "arduino-cli"], control: control)
        }
        try control.check()
        guard fm.fileExists(atPath: binary.path) else { throw ToolError.message("CLI archive has no executable.") }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        func quoted(_ url: URL) -> String { "'" + url.path.replacingOccurrences(of: "'", with: "''") + "'" }
        let yaml = "directories:\n  data: \(quoted(home.appendingPathComponent("data")))\n  downloads: \(quoted(home.appendingPathComponent("downloads")))\n  user: \(quoted(home.appendingPathComponent("user")))\nnetwork:\n  connection_timeout: 300s\n"
        try yaml.write(to: config, atomically: true, encoding: .utf8)
        report(InstallUpdate(stage: "Checking Arduino CLI", detail: "Verifying the executable on this Mac"))
        let cliVersion = try run(binary, ["--config-file", config.path, "version"], control: control)
        guard cliVersion.range(of: #"Version:\s*1\.[0-9]+\.[0-9]+"#, options: .regularExpression) != nil else {
            throw ToolError.message("Select an Arduino CLI 1.x executable. Reported version: \(cliVersion)")
        }
        // Invalidate readiness only after the replacement binary has been checked.
        for marker in [readyMarker, legacyMarker] where fm.fileExists(atPath: marker.path) { try fm.removeItem(at: marker) }
        try fm.createDirectory(at: cli.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: cli.path) { _ = try fm.replaceItemAt(cli, withItemAt: binary) }
        else { try fm.moveItem(at: binary, to: cli) }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        return try await Task.detached {
            func coreCommand(_ args: [String], stage: String) throws -> String {
                report(InstallUpdate(stage: stage, detail: "Starting Arduino CLI"))
                return try run(cli, ["--config-file", config.path] + args, control: control) { chunk in
                    let clean = chunk.replacingOccurrences(of: "\r", with: "\n")
                    let regex = try? NSRegularExpression(pattern: #"([0-9]+(?:\.[0-9]+)?)%"#)
                    let range = NSRange(clean.startIndex..., in: clean)
                    let match = regex?.matches(in: clean, range: range).last
                    let fraction = match.flatMap { Range($0.range(at: 1), in: clean) }
                        .flatMap { Double(clean[$0]) }.map { min(1, $0 / 100) }
                    let detail = clean.split(separator: "\n").last.map(String.init) ?? "Working"
                    report(InstallUpdate(stage: stage, detail: detail, fraction: fraction, log: clean))
                }
            }
            let update = try coreCommand(["core", "update-index"], stage: "Updating board index")
            let install = try coreCommand(["core", "install", "arduino:avr@1.8.6"], stage: "Downloading and installing Uno core")
            try control.check()
            try Data("ready".utf8).write(to: readyMarker, options: .atomic)
            return update + "\n" + install
        }.value
    }
    static func compile(folder: URL, name: String) throws -> (String, String) {
        guard installed else { throw ToolError.message("Install the Arduino toolchain in Settings first.") }
        let output = folder.appendingPathComponent("build", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let log = try command(["compile", "--fqbn", "arduino:avr:uno", "--output-dir", output.path, folder.appendingPathComponent(name).path])
        let hexFile = output.appendingPathComponent(name + ".ino.hex")
        let hex = try IntelHex.decode(String(contentsOf: hexFile, encoding: .utf8))
        return (hex, log)
    }
}

enum IntelHex {
    static func decode(_ text: String) throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32768), base = 0
        var foundEOF = false
        for line in text.split(whereSeparator: { $0.isNewline }) {
            guard line.first == ":" else { throw ToolError.message("Invalid Intel HEX record.") }
            let chars = Array(line.dropFirst())
            guard chars.count >= 10, chars.count % 2 == 0 else { throw ToolError.message("Invalid HEX length.") }
            var record: [UInt8] = []
            for i in stride(from: 0, to: chars.count, by: 2) {
                guard let b = UInt8(String(chars[i...i+1]), radix: 16) else { throw ToolError.message("Invalid HEX byte.") }
                record.append(b)
            }
            guard record.count == Int(record[0]) + 5, record.reduce(UInt8(0), { $0 &+ $1 }) == 0 else {
                throw ToolError.message("Invalid HEX checksum.")
            }
            let address = Int(record[1]) * 256 + Int(record[2])
            switch record[3] {
            case 0:
                guard base + address + Int(record[0]) <= bytes.count else { throw ToolError.message("Firmware exceeds Uno flash.") }
                for i in 0..<Int(record[0]) { bytes[base + address + i] = record[4+i] }
            case 1: foundEOF = true
            case 2 where record[0] == 2: base = (Int(record[4])*256 + Int(record[5])) << 4
            case 4 where record[0] == 2: base = (Int(record[4])*256 + Int(record[5])) << 16
            default: break
            }
        }
        guard foundEOF else { throw ToolError.message("Missing HEX end record.") }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
