import AppKit
import CoreGraphics
import Darwin

/// DisplayServices addresses macOS-managed brightness by display ID.
struct NativeBrightnessService {
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanChangeBrightness = @convention(c) (CGDirectDisplayID) -> Bool

    private static let library = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY | RTLD_LOCAL
    )
    private static let getBrightness = library.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: GetBrightness.self) }
    private static let setBrightness = library.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: SetBrightness.self) }
    private static let canChangeBrightness = library.flatMap { dlsym($0, "DisplayServicesCanChangeBrightness") }
        .map { unsafeBitCast($0, to: CanChangeBrightness.self) }

    @MainActor
    static func connectedDisplays() -> [DisplayInfo] {
        let names = Dictionary(NSScreen.screens.compactMap { screen in
            screen.displayID.map { ($0, screen.localizedName) }
        }, uniquingKeysWith: { first, _ in first })
        return activeDisplayIDs().map { id in
            let isBuiltIn = CGDisplayIsBuiltin(id) != 0
            let label = names[id] ?? (isBuiltIn ? "Built-in Display" : "External Display")
            return DisplayInfo(index: 0, label: label, systemUUID: displayUUID(for: id), nativeID: id, isBuiltIn: isBuiltIn)
        }
    }

    static func activeDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).filter(isInUse)
    }

    static func level(for display: DisplayInfo) -> Int? {
        guard let id = validatedID(for: display), let getBrightness, setBrightness != nil,
              display.isBuiltIn || (canChangeBrightness?(id) ?? true) else { return nil }
        var level: Float = 0
        guard getBrightness(id, &level) == 0, (0...1).contains(level) else { return nil }
        return Int((level * 100).rounded())
    }

    static func setLevel(_ level: Int, on display: DisplayInfo) throws {
        guard let id = validatedID(for: display), let setBrightness, (0...100).contains(level),
              setBrightness(id, Float(level) / 100) == 0 else {
            throw NativeBrightnessError.unavailable
        }
    }

    private static func validatedID(for display: DisplayInfo) -> CGDirectDisplayID? {
        guard let id = display.nativeID, (CGDisplayIsBuiltin(id) != 0) == display.isBuiltIn, isInUse(id),
              display.systemUUID == displayUUID(for: id) else { return nil }
        return id
    }

    private static func isInUse(_ id: CGDirectDisplayID) -> Bool {
        CGDisplayIsAsleep(id) == 0 && (CGDisplayIsActive(id) != 0 || CGDisplayIsInMirrorSet(id) != 0)
    }
}

private enum NativeBrightnessError: LocalizedError {
    case unavailable

    var errorDescription: String? { "Couldn’t change this display’s brightness through macOS." }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}

func displayUUID(for id: CGDirectDisplayID) -> UUID? {
    guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
    return UUID(uuidString: CFUUIDCreateString(nil, uuid) as String)
}
