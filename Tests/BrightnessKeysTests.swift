import Foundation

@main
struct BrightnessKeysTests {
    @MainActor
    static func main() async throws {
        let external = DisplayInfo(index: 1, label: "External", systemUUID: UUID())
        let second = DisplayInfo(index: 2, label: "Second", systemUUID: UUID())
        let builtIn = DisplayInfo(index: 0, label: "Built-in Display", systemUUID: UUID(), nativeID: 3, isBuiltIn: true)
        let screens = [
            BrightnessKeyScreen(id: 1, uuid: external.systemUUID, frame: CGRect(x: 0, y: 0, width: 2560, height: 1080), isBuiltIn: false, isMirrored: false),
            BrightnessKeyScreen(id: 2, uuid: second.systemUUID, frame: CGRect(x: -1920, y: -200, width: 1920, height: 1080), isBuiltIn: false, isMirrored: false),
            BrightnessKeyScreen(id: 3, uuid: builtIn.systemUUID, frame: CGRect(x: 427, y: -1117, width: 1728, height: 1117), isBuiltIn: true, isMirrored: false)
        ]
        let displays = [DisplayBrightness(display: external, level: 40), DisplayBrightness(display: second, level: 70),
                        DisplayBrightness(display: builtIn, level: 80)]
        let route = BrightnessKeyRouting.target
        precondition(route(CGPoint(x: 500, y: 200), screens, displays) == external)
        precondition(route(CGPoint(x: -500, y: 200), screens, displays) == second)
        let builtInPoint = CGPoint(x: 500, y: -500)
        precondition(route(builtInPoint, screens, displays) == builtIn, "The main external display must not receive the MacBook's keypress")
        precondition(route(builtInPoint, screens, Array(displays.prefix(2))) == nil)
        precondition(route(CGPoint(x: 3000, y: 200), screens, displays) == nil)
        precondition(route(CGPoint(x: 500, y: 200), screens, [DisplayBrightness(display: external, level: nil)]) == nil)
        let mirrored = BrightnessKeyScreen(id: 1, uuid: external.systemUUID, frame: screens[0].frame, isBuiltIn: false, isMirrored: true)
        precondition(route(CGPoint(x: 500, y: 200), [mirrored], displays) == nil)
        precondition(route(CGPoint(x: 500, y: 200), screens + [mirrored], displays) == nil)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (2 << 16) | (0xA << 8))?.direction == .raise)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (3 << 16) | (0xB << 8))?.isKeyDown == false)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (2 << 16) | (0xA << 8) | 1)?.isKeyDown == true)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (0 << 16) | (0xA << 8)) == nil)
        precondition(BrightnessKeyEvent(subtype: 7, data1: (2 << 16) | (0xA << 8)) == nil)

        let hardware = TestHardware(displays: displays)
        let model = DisplayLuminanceViewModel(hardware: hardware)
        await model.refresh()
        precondition(model.groupDestination(.raise) == 80, "Group controls still target the external displays")
        precondition(model.enqueueKeyboardAdjustment(.raise, on: external) == 50)
        await hardware.waitForWrite()
        precondition(model.enqueueKeyboardAdjustment(.raise, on: external) == 60)
        precondition(model.enqueueKeyboardAdjustment(.raise, on: external) == 70)
        precondition(model.enqueueKeyboardAdjustment(.lower, on: second) == 60)
        precondition(model.enqueueKeyboardAdjustment(.lower, on: builtIn) == 70)
        await hardware.releaseWrite()
        for _ in 0..<1000 {
            if model.displays.map(\.level) == [70, 60, 70] && !model.isBusy { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        precondition(model.displays.map(\.level) == [70, 60, 70], "Held keys must retain steps and keep displays independent")
        let writes = await hardware.writes
        precondition(writes.count == 4, "Repeat targets should coalesce while hardware is busy")
        precondition(writes.allSatisfy { $0.1.count == 1 })
        precondition(writes.filter { $0.1 == [builtIn] }.map(\.0) == [70])
        await testNativeSynchronization(builtIn: builtIn, ddcDisplays: [external, second])
        try await testExternalGroupKeys(builtIn: builtIn, ddcDisplays: [external, second])
        print("PASS: pointer routing, media-key decoding, held-key coalescing, native brightness mirroring and external group controls")
    }

    @MainActor
    private static func testNativeSynchronization(builtIn: DisplayInfo, ddcDisplays: [DisplayInfo]) async {
        let native = DisplayInfo(index: 0, label: "Native", systemUUID: UUID(), nativeID: 10)
        let secondNative = DisplayInfo(index: 0, label: "Second native", systemUUID: UUID(), nativeID: 11)
        let unavailable = DisplayInfo(index: 3, label: "Unavailable", systemUUID: UUID())
        let disconnected = DisplayInfo(index: 4, label: "Disconnected", systemUUID: UUID())
        let hardware = TestHardware(displays: [
            DisplayBrightness(display: builtIn, level: 35),
            DisplayBrightness(display: native, level: 40),
            DisplayBrightness(display: secondNative, level: 45),
            DisplayBrightness(display: unavailable, level: nil),
            DisplayBrightness(display: disconnected, level: 30)
        ] + ddcDisplays.map { DisplayBrightness(display: $0, level: 50) }, blockFirstWrite: false)
        let model = DisplayLuminanceViewModel(hardware: hardware)
        await model.refresh()
        let active = ddcDisplays + [native, secondNative, unavailable]
        model.setExternalGroup(ExternalBrightnessGroup(ids: [10, 11], uuids: Set(active.compactMap(\.systemUUID))))
        precondition(model.usesNativeExternalControls)
        await model.synchronizeNativeExternalBrightness()
        var writes = await hardware.writes
        precondition(writes.isEmpty, "Connecting mismatched displays should establish a baseline without a write")

        await hardware.changeLevel(62, on: native)
        await model.synchronizeNativeExternalBrightness()
        writes = await hardware.writes
        precondition(writes.count == 1 && writes[0].0 == 62)
        precondition(Set(writes[0].1) == Set(ddcDisplays + [secondNative]))
        precondition(model.displays.first { $0.display == native }?.level == 62)

        await model.synchronizeNativeExternalBrightness()
        writes = await hardware.writes
        precondition(writes.count == 1, "The app's own native writes should never echo into another group change")

        model.setExternalGroup(nil)
        await hardware.changeLevel(72, on: native)
        await model.synchronizeNativeExternalBrightness()
        writes = await hardware.writes
        precondition(writes.count == 1, "A mixed setup must not synchronize a native external control")
    }

    @MainActor
    private static func testExternalGroupKeys(builtIn: DisplayInfo, ddcDisplays: [DisplayInfo]) async throws {
        let third = DisplayInfo(index: 3, label: "Third", systemUUID: UUID())
        let externals = ddcDisplays + [third]
        let hardware = TestHardware(displays: [DisplayBrightness(display: builtIn, level: 30)] + zip(externals, [30, 50, 60]).map {
            DisplayBrightness(display: $0.0, level: $0.1)
        })
        let model = DisplayLuminanceViewModel(hardware: hardware)
        await model.refresh()
        model.setExternalGroup(ExternalBrightnessGroup(ids: [], uuids: Set(externals.compactMap(\.systemUUID))))
        precondition(!model.usesNativeExternalControls)
        precondition(model.enqueueExternalKeyboardAdjustment(.raise) == 70)
        await hardware.waitForWrite()
        precondition(model.enqueueExternalKeyboardAdjustment(.raise) == 80)
        await hardware.releaseWrite()
        for _ in 0..<1000 {
            if model.displays.map(\.level) == [30, 80, 80, 80] && !model.isBusy { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        precondition(model.displays.map(\.level) == [30, 80, 80, 80])
        let writes = await hardware.writes
        precondition(writes.map(\.0) == [70, 80])
        precondition(writes.allSatisfy { Set($0.1) == Set(externals) })
    }
}

actor TestHardware: BrightnessHardware {
    var displays: [DisplayBrightness]
    var writes: [(Int, [DisplayInfo])] = []
    private let blockFirstWrite: Bool
    private var blockedWrite: CheckedContinuation<Void, Never>?
    init(displays: [DisplayBrightness], blockFirstWrite: Bool = true) {
        self.displays = displays
        self.blockFirstWrite = blockFirstWrite
    }
    func readDisplays() async throws -> [DisplayBrightness] { displays }
    func readNativeBrightness(for targets: [DisplayInfo]) -> [DisplayInfo: Int] {
        Dictionary(uniqueKeysWithValues: displays.compactMap { reading in
            guard targets.contains(reading.display), let level = reading.level else { return nil }
            return (reading.display, level)
        })
    }
    func setBrightness(_ level: Int, on targets: [DisplayInfo], matching expectedDisplays: [DisplayInfo]) async throws -> [DisplayBrightness] {
        writes.append((level, targets))
        if blockFirstWrite && writes.count == 1 { await withCheckedContinuation { blockedWrite = $0 } }
        for target in targets { changeLevel(level, on: target) }
        return targets.map { DisplayBrightness(display: $0, level: level) }
    }
    func changeLevel(_ level: Int, on target: DisplayInfo) {
        if let index = displays.firstIndex(where: { $0.display == target }) {
            displays[index] = DisplayBrightness(display: target, level: level)
        }
    }
    func waitForWrite() async {
        while blockedWrite == nil { await Task.yield() }
    }
    func releaseWrite() { blockedWrite?.resume(); blockedWrite = nil }
}
