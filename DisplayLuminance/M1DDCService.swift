import Foundation

enum M1DDCError: LocalizedError {
    case notInstalled
    case invalidLuminance(Int)
    case commandFailed(String)
    case noDisplays

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return "Bundled m1ddc is missing from the app. Rebuild the project in Xcode."
        case .invalidLuminance(let value):
            return "Luminance must be between 0 and 100 (got \(value))."
        case .commandFailed(let message):
            return message
        case .noDisplays:
            return "No external DDC-capable displays were found."
        }
    }
}

struct DisplayInfo: Identifiable, Hashable {
    let index: Int
    let label: String
    let systemUUID: UUID?
    let nativeID: UInt32?
    let isBuiltIn: Bool

    var id: Int { nativeID.map { -Int($0) } ?? index }

    init(index: Int, label: String, systemUUID: UUID? = nil, nativeID: UInt32? = nil, isBuiltIn: Bool = false) {
        self.index = index
        self.label = label
        self.systemUUID = systemUUID
        self.nativeID = nativeID
        self.isBuiltIn = isBuiltIn
    }
}

final class M1DDCService {
    static let shared = M1DDCService()

    private(set) var executablePath: String?

    init() {
        executablePath = Self.resolveExecutablePath()
    }

    /// Bundled at `Contents/Resources/m1ddc` by the "Bundle m1ddc" build phase.
    private static func resolveExecutablePath() -> String? {
        guard let bundled = Bundle.main.url(forResource: "m1ddc", withExtension: nil)?.path else {
            return nil
        }
        guard FileManager.default.isExecutableFile(atPath: bundled) else {
            return nil
        }
        return bundled
    }

    func refreshExecutablePath() {
        executablePath = Self.resolveExecutablePath()
    }

    @discardableResult
    func run(arguments: [String]) throws -> String {
        guard let executablePath else {
            throw M1DDCError.notInstalled
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        try process.run()
        process.waitUntilExit()

        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: outData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let errorOutput = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard process.terminationStatus == 0 else {
            let message = [errorOutput, output]
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            if message.isEmpty {
                throw M1DDCError.commandFailed("m1ddc failed (exit \(process.terminationStatus)).")
            }
            throw M1DDCError.commandFailed(message)
        }

        return output
    }

    func listDisplays() throws -> [DisplayInfo] {
        let output: String
        do {
            output = try run(arguments: ["display", "list"])
        } catch {
            let probed = probeDisplays()
            if probed.isEmpty {
                throw error
            }
            return probed
        }

        guard !output.isEmpty else { throw M1DDCError.noDisplays }
        let parsed = Self.parseDisplayList(output)
        if !parsed.isEmpty {
            return parsed
        }

        let probed = probeDisplays()
        if probed.isEmpty {
            throw M1DDCError.noDisplays
        }
        return probed
    }

    /// m1ddc prints lines like: `[1] LG ULTRAWIDE (UUID)`
    private static func parseDisplayList(_ output: String) -> [DisplayInfo] {
        var displays: [DisplayInfo] = []
        let lines = output.split(whereSeparator: \.isNewline)

        for lineSub in lines {
            let line = lineSub.trimmingCharacters(in: .whitespaces)
            guard let match = line.firstMatch(of: /^\[(\d+)\]/),
                  let index = Int(match.1),
                  !displays.contains(where: { $0.index == index })
            else { continue }

            var label = String(line[match.range.upperBound...]).trimmingCharacters(in: .whitespaces)
            var systemUUID: UUID?
            if let openParen = label.lastIndex(of: "("), label.hasSuffix(")"), openParen > label.startIndex {
                let suffix = label[label.index(after: openParen)..<label.index(before: label.endIndex)]
                systemUUID = UUID(uuidString: String(suffix))
                label = String(label[..<openParen]).trimmingCharacters(in: .whitespaces)
            }
            displays.append(DisplayInfo(index: index, label: label.isEmpty ? "Display \(index)" : label, systemUUID: systemUUID))
        }

        return displays.sorted { $0.index < $1.index }
    }

    /// Probe display indices 1…max by running a lightweight m1ddc command on each.
    private func probeDisplays(maxIndex: Int = 8) -> [DisplayInfo] {
        var displays: [DisplayInfo] = []
        for index in 1 ... maxIndex {
            let ok = (try? run(arguments: ["display", "\(index)", "max", "luminance"])) != nil
            if ok {
                displays.append(DisplayInfo(index: index, label: "Display \(index)"))
            }
        }
        return displays
    }

    func setLuminance(_ value: Int, on display: DisplayInfo) throws {
        guard (0 ... 100).contains(value) else { throw M1DDCError.invalidLuminance(value) }
        let selector = displaySelector(display)
        let maxValue = fetchMaxLuminance(selector: selector)
        let writeValue: Int
        if let maxValue, maxValue > 100 {
            writeValue = Int((Double(value) * Double(maxValue) / 100).rounded())
        } else {
            writeValue = value
        }
        _ = try run(arguments: ["display", selector, "set", "luminance", "\(writeValue)"])
    }

    /// Read-only brightness query. The m1ddc `chg` command always writes to the display.
    func getLuminance(for display: DisplayInfo) throws -> Int? {
        let selector = displaySelector(display)
        let maxValue = fetchMaxLuminance(selector: selector)
        let output = try run(arguments: ["display", selector, "get", "luminance"])
        guard let raw = parseNumericOutput(output) else { return nil }
        return normalizeLuminancePercent(raw, maxValue: maxValue)
    }

    private func displaySelector(_ display: DisplayInfo) -> String {
        // Use the same identity as pointer routing even if m1ddc's display order changes.
        display.systemUUID?.uuidString ?? String(display.index)
    }

    private func fetchMaxLuminance(selector: String) -> Int? {
        guard let output = try? run(arguments: ["display", selector, "max", "luminance"]),
              let value = parseNumericOutput(output), value > 0 else { return nil }
        return value
    }

    private func normalizeLuminancePercent(_ raw: Int, maxValue: Int?) -> Int? {
        if let maxValue, maxValue > 0 {
            if maxValue <= 100, raw > maxValue {
                return nil
            }
            if maxValue <= 100, raw <= 100 {
                return min(100, max(0, raw))
            }
            let percent = Int((Double(raw) * 100.0 / Double(maxValue)).rounded())
            return min(100, max(0, percent))
        }

        if raw <= 100 {
            return raw
        }
        if raw <= 255 {
            return min(100, max(0, Int((Double(raw) * 100.0 / 255.0).rounded())))
        }
        return nil
    }

    private func parseNumericOutput(_ output: String) -> Int? {
        for line in output.split(whereSeparator: \.isNewline).reversed() {
            let trimmed = String(line).trimmingCharacters(in: .whitespaces)
            if let value = Int(trimmed) {
                return value
            }
        }
        return nil
    }

}
