import CoreGraphics
import Foundation

struct BrightnessKeyScreen {
    let id: CGDirectDisplayID
    let uuid: UUID?
    let frame: CGRect
    let isBuiltIn: Bool
    let isMirrored: Bool
}

enum BrightnessKeyRouting {
    /// The pointer and screen frames both use AppKit's global coordinates.
    static func target(at point: CGPoint, screens: [BrightnessKeyScreen], displays: [DisplayBrightness]) -> DisplayInfo? {
        let matches = screens.filter { $0.frame.contains(point) }
        guard matches.count == 1, let screen = matches.first, !screen.isMirrored else { return nil }
        let candidates = displays.filter { reading in
            guard reading.level != nil else { return false }
            if let nativeID = reading.display.nativeID { return nativeID == screen.id && reading.display.isBuiltIn == screen.isBuiltIn }
            guard !screen.isBuiltIn else { return false }
            guard let uuid = screen.uuid else { return false }
            return reading.display.systemUUID == uuid
        }
        return candidates.count == 1 ? candidates.first?.display : nil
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
