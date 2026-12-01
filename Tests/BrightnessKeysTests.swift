import Foundation

@main
struct BrightnessKeysTests {
    @MainActor
    static func main() async throws {
        let external = DisplayInfo(index: 1, label: "External", systemUUID: UUID())
        let second = DisplayInfo(index: 2, label: "Second", systemUUID: UUID())
        let screens = [
            BrightnessKeyScreen(uuid: UUID(), frame: CGRect(x: 0, y: 0, width: 1440, height: 900), isBuiltIn: true),
            BrightnessKeyScreen(uuid: external.systemUUID!, frame: CGRect(x: -1920, y: -200, width: 1920, height: 1080), isBuiltIn: false),
            BrightnessKeyScreen(uuid: second.systemUUID!, frame: CGRect(x: 0, y: -1080, width: 1920, height: 1080), isBuiltIn: false)
        ]
        let displays = [DisplayBrightness(display: external, level: 40), DisplayBrightness(display: second, level: 70)]
        let route: (CGPoint, [BrightnessKeyScreen], [DisplayBrightness]) -> BrightnessKeyRouting = BrightnessKeyRouting.target
        precondition(route(CGPoint(x: -500, y: 200), screens, displays) == .external(external))
        precondition(route(CGPoint(x: 200, y: -500), screens, displays) == .external(second))
        precondition(route(CGPoint(x: 200, y: 200), screens, displays) == .native)
        precondition(route(CGPoint(x: 3000, y: 200), screens, displays) == .native)
        precondition(route(CGPoint(x: -500, y: 200), screens, [DisplayBrightness(display: external, level: nil)]) == .external(nil))
        precondition(route(CGPoint(x: 200, y: 200), screens + [BrightnessKeyScreen(uuid: external.systemUUID!, frame: screens[0].frame, isBuiltIn: false)], displays) == .native)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (2 << 16) | (0xA << 8))?.direction == .raise)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (3 << 16) | (0xB << 8))?.isKeyDown == false)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (2 << 16) | (0xA << 8) | 1)?.isKeyDown == true)
        precondition(BrightnessKeyEvent(subtype: 8, data1: (0 << 16) | (0xA << 8)) == nil)
        precondition(BrightnessKeyEvent(subtype: 7, data1: (2 << 16) | (0xA << 8)) == nil)

        let hardware = TestHardware(displays: displays)
        let model = DisplayLuminanceViewModel(hardware: hardware)
        await model.refresh()
        precondition(model.enqueueKeyboardAdjustment(.raise, on: external) == 50)
        await hardware.waitForWrite()
        precondition(model.enqueueKeyboardAdjustment(.raise, on: external) == 60)
        precondition(model.enqueueKeyboardAdjustment(.raise, on: external) == 70)
        precondition(model.enqueueKeyboardAdjustment(.lower, on: second) == 60)
        await hardware.releaseWrite()
        for _ in 0..<1000 {
            if model.displays[0].level == 70 && model.displays[1].level == 60 && !model.isBusy { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        precondition(model.displays.map(\.level) == [70, 60], "Held keys must retain steps and keep displays independent")
        let writes = await hardware.writes
        precondition(writes.count == 3, "Repeat targets should coalesce while DDC is busy")
        precondition(writes.allSatisfy { $0.1.count == 1 })
        print("PASS: cursor routing, native-screen pass-through, media-key decoding, held-key coalescing, independent DDC writes")
    }
}

actor TestHardware: BrightnessHardware {
    var displays: [DisplayBrightness]
    var writes: [(Int, [DisplayInfo])] = []
    private var blockedWrite: CheckedContinuation<Void, Never>?
    init(displays: [DisplayBrightness]) { self.displays = displays }
    func readDisplays() async throws -> [DisplayBrightness] { displays }
    func setBrightness(_ level: Int, on targets: [DisplayInfo], matching expectedDisplays: [DisplayInfo]) async throws -> [DisplayBrightness] {
        writes.append((level, targets))
        if writes.count == 1 { await withCheckedContinuation { blockedWrite = $0 } }
        return targets.map { DisplayBrightness(display: $0, level: level) }
    }
    func waitForWrite() async {
        while blockedWrite == nil { await Task.yield() }
    }
    func releaseWrite() { blockedWrite?.resume(); blockedWrite = nil }
}
