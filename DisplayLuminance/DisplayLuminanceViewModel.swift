import Combine
import Foundation

enum BrightnessDirection: CaseIterable, Hashable {
    case lower
    case raise

    func destination(from level: Int) -> Int {
        switch self {
        case .lower:
            return max(0, (level - 1) / 10 * 10)
        case .raise:
            return min(100, (level / 10 + 1) * 10)
        }
    }
}

struct BrightnessWriteFailure {
    let destination: Int
    let message: String
}

struct DisplayBrightness: Identifiable {
    let display: DisplayInfo
    let level: Int?
    var failure: BrightnessWriteFailure?

    var id: Int { display.id }
    var screenIntensity: Double { Double(level ?? 0) / 100 }
    var usesWarmTint: Bool { !id.isMultiple(of: 2) }

    var spokenLevel: String { level.map { "\($0) percent" } ?? "Unavailable" }
}

struct BrightnessSummary {
    let lowest: Int
    let highest: Int

    init?(levels: [Int]) {
        guard let lowest = levels.min(), let highest = levels.max() else { return nil }
        self.lowest = lowest
        self.highest = highest
    }
}

protocol BrightnessHardware: Sendable {
    func readDisplays() async throws -> [DisplayBrightness]
    func readBrightness(for displays: [DisplayInfo]) async -> [DisplayInfo: Int]
    func setBrightness(
        _ level: Int,
        on targets: [DisplayInfo],
        matching expectedDisplays: [DisplayInfo]
    ) async throws -> [DisplayBrightness]
}

/// Serializes hardware access and keeps synchronous calls off the main actor.
actor DisplayBrightnessHardware: BrightnessHardware {
    private let service = M1DDCService()

    func readDisplays() async throws -> [DisplayBrightness] {
        service.refreshExecutablePath()
        let nativeDisplays = await NativeBrightnessService.connectedDisplays()
        let nativeReadings = nativeDisplays.compactMap { display -> DisplayBrightness? in
            let level = readLevel(for: display)
            guard display.isBuiltIn || level != nil else { return nil }
            return DisplayBrightness(display: display, level: level)
        }
        do {
            return nativeReadings + (try ddcDisplays(excluding: nativeReadings.map(\.display))).map {
                DisplayBrightness(display: $0, level: readLevel(for: $0))
            }
        } catch {
            guard !nativeReadings.isEmpty else { throw error }
            return nativeReadings
        }
    }

    func readBrightness(for displays: [DisplayInfo]) -> [DisplayInfo: Int] {
        Dictionary(uniqueKeysWithValues: displays.compactMap { display in
            readLevel(for: display).map { (display, $0) }
        })
    }

    func setBrightness(
        _ level: Int,
        on targets: [DisplayInfo],
        matching expectedDisplays: [DisplayInfo]
    ) throws -> [DisplayBrightness] {
        var ddcError: Error?
        if targets.contains(where: { $0.nativeID == nil }) {
            do {
                // Index-only fallback displays can reorder on reconnect.
                guard try ddcDisplays(excluding: expectedDisplays.filter({ $0.nativeID != nil })) ==
                        expectedDisplays.filter({ $0.nativeID == nil }) else {
                    throw M1DDCError.commandFailed("The connected displays changed. Refresh the list and try again.")
                }
            } catch {
                ddcError = error
            }
        }

        return targets.map { display in
            if display.nativeID == nil, let ddcError {
                return DisplayBrightness(display: display, level: nil,
                                         failure: BrightnessWriteFailure(destination: level, message: ddcError.localizedDescription))
            }
            do {
                if display.nativeID != nil {
                    try NativeBrightnessService.setLevel(level, on: display)
                } else {
                    try service.setLuminance(level, on: display)
                }
                return DisplayBrightness(display: display, level: level)
            } catch {
                return DisplayBrightness(
                    display: display,
                    level: readLevel(for: display),
                    failure: BrightnessWriteFailure(destination: level, message: error.localizedDescription)
                )
            }
        }
    }

    private func ddcDisplays(excluding nativeDisplays: [DisplayInfo]) throws -> [DisplayInfo] {
        let nativeUUIDs = Set(nativeDisplays.compactMap(\.systemUUID))
        return try service.listDisplays().filter { display in
            display.systemUUID.map { !nativeUUIDs.contains($0) } ?? true
        }
    }

    private func readLevel(for display: DisplayInfo) -> Int? {
        if display.nativeID != nil { return NativeBrightnessService.level(for: display) }
        guard let level = try? service.getLuminance(for: display),
              (0...100).contains(level) else { return nil }
        return level
    }
}

@MainActor
final class DisplayLuminanceViewModel: ObservableObject {
    enum Activity {
        case refreshing
        case adjusting
    }

    @Published private(set) var displays: [DisplayBrightness] = []
    @Published private(set) var activity: Activity?
    @Published private(set) var errorMessage: String?

    private let hardware: any BrightnessHardware
    private var keyboardTargets: [DisplayInfo: Int] = [:]
    private var keyboardTask: Task<Void, Never>?
    private var refreshPending = false
    private var externalGroup: ExternalBrightnessGroup?
    private var observationGeneration = 0
    private var pollingNativeBrightness = false
    private var nativeLevels: [DisplayInfo: Int] = [:]
    private var brightnessObservation: AnyCancellable?
    private var pollingBrightness = false
    private var missedBrightnessReads = Set<DisplayInfo>()

    init(hardware: any BrightnessHardware = DisplayBrightnessHardware()) {
        self.hardware = hardware
    }

    var isBusy: Bool { activity != nil }
    var externalDisplays: [DisplayBrightness] { displays.filter { !$0.display.isBuiltIn } }
    var hasUnknownLevels: Bool { externalDisplays.contains { $0.level == nil } }
    var summary: BrightnessSummary? { BrightnessSummary(levels: externalDisplays.compactMap(\.level)) }

    // Number only repeated model names, in the same order as the list and menu.
    // Hardware matching continues to use the unmodified display identity.
    func displayNumber(for display: DisplayInfo) -> Int? {
        let matches = displays.filter { $0.display.label == display.label }
        guard matches.count > 1, let index = matches.firstIndex(where: { $0.id == display.id }) else { return nil }
        return index + 1
    }

    func displayName(for display: DisplayInfo) -> String {
        guard let number = displayNumber(for: display) else { return display.label }
        return "\(display.label) (\(number))"
    }

    var menuBarAccessibilityValue: String {
        if activity == .refreshing { return "Looking for displays" }
        if displays.isEmpty { return "Unavailable" }
        return displays.map { "\(displayName(for: $0.display)), \($0.spokenLevel)" }.joined(separator: ". ")
    }

    var menuBarBrightness: String {
        let levels = displays.map(\.level)
        let knownLevels = levels.compactMap { $0 }
        guard let summary = BrightnessSummary(levels: knownLevels) else { return "—" }

        if knownLevels.count == levels.count {
            if summary.lowest == summary.highest { return "\(summary.lowest)%" }
            if levels.count > 2 { return "\(summary.lowest)–\(summary.highest)%" }
        }
        if levels.count == 2 {
            return levels.map { $0.map { "\($0)%" } ?? "—" }.joined(separator: " / ")
        }
        return "—"
    }

    func startObservingBrightness() {
        guard brightnessObservation == nil else { return }
        brightnessObservation = Timer.publish(every: 5, tolerance: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in Task { await self?.synchronizeBrightnessReadings() } }
    }

    /// Updates readings from hardware controls without changing the displays or showing refresh activity.
    func synchronizeBrightnessReadings() async {
        guard !isBusy, !refreshPending, !pollingBrightness else { return }
        let linkedNative = Set(linkedExternalDisplays.map(\.display).filter { $0.nativeID != nil })
        let targets = displays.map(\.display).filter { !linkedNative.contains($0) }
        guard !targets.isEmpty else { return }

        pollingBrightness = true
        defer { pollingBrightness = false }
        let generation = observationGeneration
        let levels = await hardware.readBrightness(for: targets)
        guard observationGeneration == generation, !isBusy, !refreshPending else { return }

        let missed = Set(targets.filter { levels[$0] == nil })
        // A DDC read can briefly fail while another app is adjusting the same monitor.
        let observed = Set(levels.keys).union(missed.intersection(missedBrightnessReads))
        missedBrightnessReads = missed
        guard displays.contains(where: { observed.contains($0.display) && $0.level != levels[$0.display] }) else {
            return
        }
        displays = displays.map { reading in
            guard observed.contains(reading.display) else { return reading }
            return DisplayBrightness(display: reading.display, level: levels[reading.display], failure: reading.failure)
        }
    }

    func groupDestination(_ direction: BrightnessDirection) -> Int? {
        guard !hasUnknownLevels, let summary else { return nil }
        // Step past the relevant edge of a mixed range so every display moves in the chosen direction.
        return direction.destination(from: direction == .lower ? summary.lowest : summary.highest)
    }

    func canSetGroup(to destination: Int) -> Bool {
        !isBusy && externalDisplays.contains { $0.level != destination }
    }

    func refresh() async {
        keyboardTargets.removeAll()
        observationGeneration &+= 1
        nativeLevels.removeAll()
        missedBrightnessReads.removeAll()
        guard !isBusy else {
            refreshPending = true
            return
        }
        refreshPending = false
        activity = .refreshing
        errorMessage = nil
        defer { operationDidFinish() }

        do {
            displays = try await hardware.readDisplays()
        } catch M1DDCError.noDisplays {
            displays = []
        } catch {
            displays = []
            errorMessage = error.localizedDescription
        }
    }

    func adjustAll(_ direction: BrightnessDirection) async {
        guard let destination = groupDestination(direction), canSetGroup(to: destination) else { return }
        await setBrightness(destination, on: externalDisplays.map(\.display))
    }

    func adjust(_ direction: BrightnessDirection, on display: DisplayInfo) async {
        guard let level = displays.first(where: { $0.display == display })?.level else { return }
        let destination = direction.destination(from: level)
        guard destination != level else { return }
        await setBrightness(destination, on: [display])
    }

    func retry(_ display: DisplayInfo) async {
        guard let failure = displays.first(where: { $0.display == display })?.failure else { return }
        await setBrightness(failure.destination, on: [display])
    }

    var usesNativeExternalControls: Bool {
        linkedExternalDisplays.contains { $0.display.nativeID != nil }
    }

    func setExternalGroup(_ group: ExternalBrightnessGroup?) {
        guard externalGroup != group else { return }
        externalGroup = group
        observationGeneration &+= 1
        nativeLevels.removeAll()
        cancelKeyboardAdjustments()
    }

    /// Observes native brightness sliders and keys without intercepting their changes.
    func synchronizeNativeExternalBrightness() async {
        guard !isBusy, !refreshPending, !pollingNativeBrightness else { return }
        let nativeDisplays = linkedExternalDisplays.compactMap { reading in
            reading.display.nativeID == nil ? nil : reading.display
        }
        guard !nativeDisplays.isEmpty else { return }
        pollingNativeBrightness = true
        defer { pollingNativeBrightness = false }
        let generation = observationGeneration
        let measuredLevels = await hardware.readBrightness(for: nativeDisplays)
        guard observationGeneration == generation, !isBusy, !refreshPending else { return }

        // Establish a baseline on connection. An initial difference should not change either screen.
        let changedLevels = nativeDisplays.compactMap { display -> (level: Int, change: Int)? in
            guard let old = nativeLevels[display], let new = measuredLevels[display], new != old else { return nil }
            return (new, abs(new - old))
        }
        nativeLevels = measuredLevels
        if displays.contains(where: { reading in measuredLevels[reading.display].map { $0 != reading.level } ?? false }) {
            displays = displays.map { reading in
                guard let level = measuredLevels[reading.display], level != reading.level else { return reading }
                return DisplayBrightness(display: reading.display, level: level)
            }
        }
        guard let destination = changedLevels.max(by: { $0.change < $1.change })?.level else { return }
        let targets = linkedExternalDisplays.filter { $0.level != destination }.map(\.display)
        guard !targets.isEmpty else { return }
        await setBrightness(destination, on: targets)
    }

    /// Accumulate repeated presses against the requested level, including an in-flight write.
    @discardableResult
    func enqueueKeyboardAdjustment(_ direction: BrightnessDirection, for target: BrightnessKeyTarget) -> Int? {
        guard activity != .refreshing, !refreshPending else { return nil }
        let readings: [DisplayBrightness]
        switch target {
        case .builtIn(let display):
            readings = displays.filter { $0.display == display && $0.level != nil }
        case .external(let group):
            readings = adjustableDisplays(in: group)
        }
        let levels = readings.compactMap { keyboardTargets[$0.display] ?? $0.level }
        guard let summary = BrightnessSummary(levels: levels) else { return nil }
        let destination = direction.destination(from: direction == .lower ? summary.lowest : summary.highest)
        for reading in readings { keyboardTargets[reading.display] = destination }
        scheduleKeyboardWrite()
        return destination
    }

    private var linkedExternalDisplays: [DisplayBrightness] {
        guard let externalGroup else { return [] }
        return adjustableDisplays(in: externalGroup)
    }

    private func adjustableDisplays(in group: ExternalBrightnessGroup) -> [DisplayBrightness] {
        externalDisplays.filter { $0.level != nil && group.contains($0.display) }
    }

    func cancelKeyboardAdjustments() {
        keyboardTargets.removeAll()
    }

    private func scheduleKeyboardWrite() {
        let eligible = externalGroup == nil ? displays.filter { $0.level != nil } : linkedExternalDisplays
        let eligibleDisplays = Set(eligible.map(\.display))
        keyboardTargets = keyboardTargets.filter { eligibleDisplays.contains($0.key) }
        guard !isBusy, !refreshPending, keyboardTask == nil, !keyboardTargets.isEmpty else { return }
        keyboardTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.keyboardTask = nil
                self.scheduleKeyboardWrite()
            }
            guard !self.isBusy,
                  let display = self.displays.map(\.display).first(where: { self.keyboardTargets[$0] != nil }),
                  let target = self.keyboardTargets[display] else { return }
            let batch = display.isBuiltIn ? [display] : self.externalDisplays.compactMap { reading in
                self.keyboardTargets[reading.display] == target ? reading.display : nil
            }
            let targets = batch.filter { display in self.displays.first { $0.display == display }?.level != target }
            if !targets.isEmpty { await self.setBrightness(target, on: targets) }
            for display in batch {
                let result = self.displays.first(where: { $0.display == display })
                if result == nil || result?.failure != nil || self.keyboardTargets[display] == target {
                    self.keyboardTargets.removeValue(forKey: display)
                }
            }
        }
    }

    private func operationDidFinish() {
        activity = nil
        if refreshPending {
            Task { await refresh() }
        } else {
            scheduleKeyboardWrite()
        }
    }

    private func setBrightness(_ level: Int, on targets: [DisplayInfo]) async {
        guard !isBusy else { return }
        observationGeneration &+= 1
        let generation = observationGeneration
        activity = .adjusting
        errorMessage = nil
        defer { operationDidFinish() }

        do {
            let results = try await hardware.setBrightness(level, on: targets, matching: displays.map(\.display))
            let updates = Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0) })
            displays = displays.map { updates[$0.id] ?? $0 }
            missedBrightnessReads.subtract(results.map(\.display))
            // Account for app-initiated changes so they are never echoed back as native input.
            if observationGeneration == generation {
                for reading in results where reading.display.nativeID != nil {
                    nativeLevels[reading.display] = reading.level
                }
            }
        } catch {
            displays = []
            errorMessage = error.localizedDescription
        }
    }
}
