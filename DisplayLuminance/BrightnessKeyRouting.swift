import CoreGraphics
import Foundation

struct BrightnessKeyScreen {
    struct Display {
        let id: CGDirectDisplayID
        let uuid: UUID?
        let isBuiltIn: Bool
    }

    let frame: CGRect
    let display: Display
    let mirrorSource: Display?
}

enum BrightnessKeyTarget: Equatable {
    case builtIn(DisplayInfo)
    case external(ExternalBrightnessGroup)
}

enum BrightnessKeyRouting {
    /// The pointer and screen frames both use AppKit's global coordinates.
    static func target(at point: CGPoint, screens: [BrightnessKeyScreen], displays: [DisplayBrightness]) -> BrightnessKeyTarget? {
        let matches = screens.filter { $0.frame.contains(point) }.map { $0.mirrorSource ?? $0.display }
        guard let source = matches.first, matches.allSatisfy({ $0.id == source.id }) else { return nil }
        if !source.isBuiltIn {
            let externalDisplays = (screens.map(\.display) + screens.compactMap(\.mirrorSource)).filter { !$0.isBuiltIn }
            return .external(ExternalBrightnessGroup(
                ids: Set(externalDisplays.map(\.id)), uuids: Set(externalDisplays.compactMap(\.uuid))
            ))
        }
        let candidates = displays.filter {
            $0.level != nil && $0.display.isBuiltIn && $0.display.nativeID == source.id
        }
        guard candidates.count == 1, let reading = candidates.first else { return nil }
        return .builtIn(reading.display)
    }
}

struct ExternalBrightnessGroup: Equatable {
    let ids: Set<CGDirectDisplayID>
    let uuids: Set<UUID>

    static func current() -> Self? {
        let ids = NativeBrightnessService.activeDisplayIDs()
        guard !ids.isEmpty, ids.allSatisfy({ CGDisplayIsBuiltin($0) == 0 }) else { return nil }
        return Self(ids: Set(ids), uuids: Set(ids.compactMap { displayUUID(for: $0) }))
    }

    func contains(_ display: DisplayInfo) -> Bool {
        guard !display.isBuiltIn else { return false }
        if let id = display.nativeID { return ids.contains(id) }
        // The hardware layer revalidates index-only DDC monitors against its catalog before a write.
        return display.systemUUID.map(uuids.contains) ?? true
    }
}

struct BrightnessKeyEvent {
    let direction: BrightnessDirection
    let isKeyDown: Bool

    init?(subtype: Int, data1: Int) {
        // IOKit/hidsystem: NX_SUBTYPE_AUX_CONTROL_BUTTONS, NX_KEYTYPE_BRIGHTNESS_*, NX_KEYDOWN/UP.
        guard subtype == 8 else { return nil }
        switch (data1 >> 16) & 0xFFFF {
        case 2: direction = .raise
        case 3: direction = .lower
        default: return nil
        }
        let state = (data1 >> 8) & 0xFF
        guard state == 0xA || state == 0xB else { return nil }
        isKeyDown = state == 0xA
    }
}
