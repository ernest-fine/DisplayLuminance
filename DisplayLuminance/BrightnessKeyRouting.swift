import CoreGraphics
import Foundation

struct BrightnessKeyScreen {
    let uuid: UUID
    let frame: CGRect
    let isBuiltIn: Bool
}

enum BrightnessKeyRouting: Equatable {
    case native
    case external(DisplayInfo?)

    /// The pointer and display bounds both use Core Graphics' global coordinates.
    static func target(at point: CGPoint, screens: [BrightnessKeyScreen], displays: [DisplayBrightness]) -> Self {
        let matches = screens.filter { $0.frame.contains(point) }
        // Mirrored or overlapping screens have no unambiguous cursor target.
        guard matches.count == 1, let screen = matches.first, !screen.isBuiltIn else { return .native }
        let candidates = displays.filter { $0.display.systemUUID == screen.uuid && $0.level != nil }
        return .external(candidates.count == 1 ? candidates.first?.display : nil)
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
