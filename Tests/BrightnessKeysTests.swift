import Foundation

@main
struct BrightnessKeysTests {
    @MainActor
    static func main() async throws {
        let external = DisplayInfo(index: 1, label: "External", systemUUID: UUID())
        let second = DisplayInfo(index: 2, label: "Second", systemUUID: UUID())
        let builtIn = DisplayInfo(index: 0, label: "Built-in Display", systemUUID: UUID(), nativeID: 3, isBuiltIn: true)
        let unavailable = DisplayInfo(index: 4, label: "Unavailable", systemUUID: UUID())
        let disconnected = DisplayInfo(index: 5, label: "Disconnected", systemUUID: UUID())
        let externalScreen = BrightnessKeyScreen.Display(id: 1, uuid: external.systemUUID, isBuiltIn: false)
        let secondScreen = BrightnessKeyScreen.Display(id: 2, uuid: second.systemUUID, isBuiltIn: false)
        let builtInScreen = BrightnessKeyScreen.Display(id: 3, uuid: builtIn.systemUUID, isBuiltIn: true)
        let unavailableScreen = BrightnessKeyScreen.Display(id: 4, uuid: unavailable.systemUUID, isBuiltIn: false)
        let screens = [
            BrightnessKeyScreen(frame: CGRect(x: 0, y: 0, width: 2560, height: 1080), display: externalScreen, mirrorSource: nil),
            BrightnessKeyScreen(frame: CGRect(x: -1920, y: -200, width: 1920, height: 1080), display: secondScreen, mirrorSource: nil),
            BrightnessKeyScreen(frame: CGRect(x: 427, y: -1117, width: 1728, height: 1117), display: builtInScreen, mirrorSource: nil),
            BrightnessKeyScreen(frame: CGRect(x: 2560, y: 0, width: 1920, height: 1080), display: unavailableScreen, mirrorSource: nil)
        ]
        let displays = [DisplayBrightness(display: external, level: 40), DisplayBrightness(display: second, level: 70),
                        DisplayBrightness(display: builtIn, level: 90), DisplayBrightness(display: unavailable, level: nil),
                        DisplayBrightness(display: disconnected, level: 35)]
        let externalTarget = BrightnessKeyTarget.external(ExternalBrightnessGroup(
            ids: [1, 2, 4], uuids: Set([external, second, unavailable].compactMap(\.systemUUID))
        ))
        let route = BrightnessKeyRouting.target
        precondition(route(CGPoint(x: 500, y: 200), screens, displays) == externalTarget)
        precondition(route(CGPoint(x: -500, y: 200), screens, displays) == externalTarget)
        precondition(route(CGPoint(x: 3000, y: 200), screens, displays) == externalTarget,
                     "An unsupported external screen can still target the other external displays")
        precondition(route(CGPoint(x: 500, y: 200), [screens[0], screens[2]], displays) ==
                     .external(ExternalBrightnessGroup(ids: [1], uuids: Set([external].compactMap(\.systemUUID)))))
        let builtInPoint = CGPoint(x: 500, y: -500)
        precondition(route(builtInPoint, screens, displays) == .builtIn(builtIn))
        precondition(route(builtInPoint, screens, Array(displays.prefix(2))) == nil)
        precondition(route(CGPoint(x: 4700, y: 200), screens, displays) == nil)
        let sharedFrame = screens[0].frame
        let sharedPoint = CGPoint(x: 500, y: 200)
        let builtInFollower = BrightnessKeyScreen(frame: sharedFrame, display: builtInScreen, mirrorSource: externalScreen)
        let mirroredTarget = BrightnessKeyTarget.external(ExternalBrightnessGroup(
            ids: [externalScreen.id], uuids: Set([external].compactMap(\.systemUUID))
        ))
        precondition(route(sharedPoint, [builtInFollower, screens[0]], displays) == mirroredTarget,
                     "Use the external mirror source for the shared desktop")
        precondition(route(sharedPoint, [builtInFollower], displays) == mirroredTarget,
                     "The source should remain eligible when AppKit only reports the follower")
        precondition(route(sharedPoint, [screens[0]], displays) == mirroredTarget)

        let externalFollower = BrightnessKeyScreen(frame: sharedFrame, display: externalScreen, mirrorSource: builtInScreen)
        precondition(route(sharedPoint, [externalFollower], displays) == .builtIn(builtIn),
                     "Use the MacBook brightness when it is the mirror source")
        let overlappingScreen = BrightnessKeyScreen(frame: sharedFrame, display: builtInScreen, mirrorSource: nil)
        precondition(route(sharedPoint, [overlappingScreen, screens[0]], displays) == nil,
                     "Overlapping screens with different sources are ambiguous")
        precondition(BrightnessKeyEvent(subtype: 8, data1: (2 << 16) | (0xA << 8))?.direction == .raise)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (3 << 16) | (0xB << 8))?.isKeyDown == false)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (2 << 16) | (0xA << 8) | 1)?.isKeyDown == true)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (0 << 16) | (0xA << 8)) == nil)
        precondition(BrightnessKeyEvent(subtype: 7, data1: (2 << 16) | (0xA << 8)) == nil)

        let hardware = TestHardware(displays: displays)
        let model = DisplayLuminanceViewModel(hardware: hardware)
        await model.refresh()
        precondition(model.enqueueKeyboardAdjustment(.raise, for: externalTarget) == 80)
        await hardware.waitForWrite()
        precondition(model.enqueueKeyboardAdjustment(.raise, for: externalTarget) == 90)
        precondition(model.enqueueKeyboardAdjustment(.raise, for: externalTarget) == 100)
        precondition(model.enqueueKeyboardAdjustment(.raise, for: .builtIn(builtIn)) == 100)
        await hardware.releaseWrite()
        for _ in 0..<1000 {
            if model.displays.map(\.level) == [100, 100, 100, nil, 35] && !model.isBusy { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        precondition(model.displays.map(\.level) == [100, 100, 100, nil, 35])
        let writes = await hardware.writes
        precondition(writes.count == 3, "Repeat targets should coalesce while hardware is busy")
        precondition(writes.filter { Set($0.1) == Set([external, second]) }.map(\.0) == [80, 100])
        precondition(writes.filter { $0.1 == [builtIn] }.map(\.0) == [100],
                     "Matching levels must not merge the built-in display into the external group")
        await testNativeSynchronization(builtIn: builtIn, ddcDisplays: [external, second])
        try await testExternalGroupKeys(builtIn: builtIn, ddcDisplays: [external, second])
        await testMenuBarBrightness(external, second)
        await testDisplayPresentation(builtIn: builtIn)
        await testAdjustmentDestinations(external, second)
        print("PASS: brightness keys, native synchronization, external groups, menu bar readings and display controls")
    }

    @MainActor
    private static func testDisplayPresentation(builtIn: DisplayInfo) async {
        let first = DisplayInfo(index: 0, label: "DELL U2720Q", nativeID: 11)
        let second = DisplayInfo(index: 0, label: "DELL U2720Q", nativeID: 10)
        let readings = [DisplayBrightness(display: first, level: 43), DisplayBrightness(display: builtIn, level: 0),
                        DisplayBrightness(display: second, level: nil)]
        precondition(readings[0].usesWarmTint && !readings[2].usesWarmTint, "Native display IDs are negative")
        let model = DisplayLuminanceViewModel(hardware: TestHardware(displays: readings))
        precondition(model.menuBarAccessibilityValue == "Unavailable")
        await model.refresh()
        precondition(model.displayName(for: first) == "DELL U2720Q (1)")
        precondition(model.displayName(for: second) == "DELL U2720Q (2)")
        precondition(model.displayNumber(for: builtIn) == nil && model.displayName(for: builtIn) == builtIn.label)
        precondition(model.menuBarAccessibilityValue ==
                     "DELL U2720Q (1), 43 percent. Built-in Display, 0 percent. DELL U2720Q (2), Unavailable")
    }

    @MainActor
    private static func testAdjustmentDestinations(_ first: DisplayInfo, _ second: DisplayInfo) async {
        for (level, lower, raise) in [(0, 0, 10), (43, 40, 50), (50, 40, 60), (100, 90, 100)] {
            precondition(BrightnessDirection.lower.destination(from: level) == lower)
            precondition(BrightnessDirection.raise.destination(from: level) == raise)
        }

        let hardware = TestHardware(displays: [
            DisplayBrightness(display: first, level: 43), DisplayBrightness(display: second, level: nil)
        ], blockFirstWrite: false)
        let model = DisplayLuminanceViewModel(hardware: hardware)
        await model.refresh()
        precondition(model.groupDestination(.lower) == nil && model.groupDestination(.raise) == nil)
        await model.adjustAll(.raise)
        await model.adjust(.lower, on: second)
        let writes = await hardware.writes
        precondition(writes.isEmpty, "An unknown reading blocks both group and individual adjustments to that display")

        await hardware.changeLevel(99, on: second)
        await model.refresh()
        precondition(model.groupDestination(.lower) == 40 && model.groupDestination(.raise) == 100)
        await model.adjustAll(.raise)
        precondition(model.displays.map(\.level) == [100, 100] && !model.canSetGroup(to: 100))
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
        let group = ExternalBrightnessGroup(ids: [], uuids: Set(externals.compactMap(\.systemUUID)))
        model.setExternalGroup(group)
        precondition(!model.usesNativeExternalControls)
        precondition(model.enqueueKeyboardAdjustment(.raise, for: .external(group)) == 70)
        await hardware.waitForWrite()
        precondition(model.enqueueKeyboardAdjustment(.raise, for: .external(group)) == 80)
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

    @MainActor
    private static func testMenuBarBrightness(_ first: DisplayInfo, _ second: DisplayInfo) async {
        let hardware = TestHardware(displays: [
            DisplayBrightness(display: first, level: 70),
            DisplayBrightness(display: second, level: 70)
        ], blockFirstWrite: false)
        let model = DisplayLuminanceViewModel(hardware: hardware)
        precondition(model.menuBarBrightness == "—")
        await model.refresh()
        precondition(model.menuBarBrightness == "70%")

        await hardware.changeLevel(60, on: second)
        await model.synchronizeBrightnessReadings()
        precondition(model.menuBarBrightness == "70% / 60%", "An outside change should appear in display order")

        await hardware.changeLevel(nil, on: second)
        await model.synchronizeBrightnessReadings()
        precondition(model.menuBarBrightness == "70% / 60%", "A single missed read should preserve the last level")
        await model.synchronizeBrightnessReadings()
        precondition(model.menuBarBrightness == "70% / —", "An unreadable display should not appear uniform")

        await hardware.blockNextReading()
        let reading = Task { await model.synchronizeBrightnessReadings() }
        await hardware.waitForReading()
        await model.adjust(.raise, on: first)
        await hardware.releaseReading()
        await reading.value
        precondition(model.menuBarBrightness == "80% / —", "A background read must not overwrite a newer write")
        let writes = await hardware.writes
        precondition(writes.count == 1, "Brightness observation should not write to displays")
    }
}

actor TestHardware: BrightnessHardware {
    var displays: [DisplayBrightness]
    var writes: [(Int, [DisplayInfo])] = []
    private let blockFirstWrite: Bool
    private var blockedWrite: CheckedContinuation<Void, Never>?
    private var shouldBlockReading = false
    private var blockedReading: CheckedContinuation<Void, Never>?
    init(displays: [DisplayBrightness], blockFirstWrite: Bool = true) {
        self.displays = displays
        self.blockFirstWrite = blockFirstWrite
    }
    func readDisplays() async throws -> [DisplayBrightness] { displays }
    func readBrightness(for targets: [DisplayInfo]) async -> [DisplayInfo: Int] {
        let readings = Dictionary(uniqueKeysWithValues: displays.compactMap { reading -> (DisplayInfo, Int)? in
            guard targets.contains(reading.display), let level = reading.level else { return nil }
            return (reading.display, level)
        })
        if shouldBlockReading {
            shouldBlockReading = false
            await withCheckedContinuation { blockedReading = $0 }
        }
        return readings
    }
    func setBrightness(_ level: Int, on targets: [DisplayInfo], matching expectedDisplays: [DisplayInfo]) async throws -> [DisplayBrightness] {
        writes.append((level, targets))
        if blockFirstWrite && writes.count == 1 { await withCheckedContinuation { blockedWrite = $0 } }
        for target in targets { changeLevel(level, on: target) }
        return targets.map { DisplayBrightness(display: $0, level: level) }
    }
    func changeLevel(_ level: Int?, on target: DisplayInfo) {
        if let index = displays.firstIndex(where: { $0.display == target }) {
            displays[index] = DisplayBrightness(display: target, level: level)
        }
    }
    func waitForWrite() async {
        while blockedWrite == nil { await Task.yield() }
    }
    func releaseWrite() { blockedWrite?.resume(); blockedWrite = nil }
    func blockNextReading() { shouldBlockReading = true }
    func waitForReading() async {
        while blockedReading == nil { await Task.yield() }
    }
    func releaseReading() { blockedReading?.resume(); blockedReading = nil }
}
