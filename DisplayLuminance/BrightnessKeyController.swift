import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import SwiftUI

@MainActor
final class BrightnessKeyController: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var status: Status = .off

    enum Status: String {
        case off = ""
        case needsPermission = "Allow Display Luminance in System Settings → Privacy & Security → Accessibility."
        case active = "Keep the app running to use the brightness keys in other apps."
        case unavailable = "Could not capture brightness keys. Check Accessibility permission."
    }

    private func setStatus(_ newStatus: Status) {
        if status != newStatus { status = newStatus }
    }

    private let viewModel: DisplayLuminanceViewModel
    private let defaults: UserDefaults
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var subscriptions = Set<AnyCancellable>()
    private var swallowedKeys = Set<BrightnessDirection>()
    private let hud = BrightnessKeyHUD()
    private var started = false

    init(viewModel: DisplayLuminanceViewModel, defaults: UserDefaults = .standard) {
        self.viewModel = viewModel
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: "cursorBrightnessKeysEnabled")
    }

    func start() {
        guard !started else { return }
        started = true
        Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.updateEventTap() }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                self.viewModel.cancelKeyboardAdjustments()
                Task { await self.viewModel.refresh() }
            }
            .store(in: &subscriptions)
        updateEventTap()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: "cursorBrightnessKeysEnabled")
        if enabled && !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        updateEventTap()
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    private func updateEventTap() {
        guard isEnabled else {
            stopEventTap()
            setStatus(.off)
            return
        }
        guard AXIsProcessTrusted() else {
            stopEventTap()
            setStatus(.needsPermission)
            return
        }
        if let eventTap, CFMachPortIsValid(eventTap) {
            if !CGEvent.tapIsEnabled(tap: eventTap) { CGEvent.tapEnable(tap: eventTap, enable: true) }
            setStatus(.active)
            return
        }
        stopEventTap()
        // System-defined media events are NSEvent type 14, outside CGEventType's named cases.
        let mask = CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                // The source is installed exclusively on the main run loop.
                let controller = Unmanaged<BrightnessKeyController>.fromOpaque(context).takeUnretainedValue()
                return controller.handle(type: type, event: event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            setStatus(.unavailable)
            return
        }
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        setStatus(.active)
    }

    private func stopEventTap() {
        guard eventTap != nil else { return }
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
        }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        eventTap = nil
        runLoopSource = nil
        swallowedKeys.removeAll()
        viewModel.cancelKeyboardAdjustments()
        hud.hide()
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            swallowedKeys.removeAll()
            if isEnabled, let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard isEnabled, type.rawValue == NSEvent.EventType.systemDefined.rawValue,
              let nsEvent = NSEvent(cgEvent: event),
              let key = BrightnessKeyEvent(subtype: Int(nsEvent.subtype.rawValue), data1: nsEvent.data1) else {
            return Unmanaged.passUnretained(event)
        }
        if !key.isKeyDown {
            return swallowedKeys.remove(key.direction) != nil ? nil : Unmanaged.passUnretained(event)
        }
        // Preserve Apple's Option/Control/Command brightness shortcuts.
        guard nsEvent.modifierFlags.intersection([.option, .control, .command, .shift]).isEmpty else {
            return Unmanaged.passUnretained(event)
        }
        // CGEvent.location shares CGDisplayBounds coordinates; NSEvent.mouseLocation does not.
        guard let point = CGEvent(source: nil)?.location else { return Unmanaged.passUnretained(event) }
        let screens = Self.onlineScreens()
        switch BrightnessKeyRouting.target(at: point, screens: screens, displays: viewModel.displays) {
        case .native:
            swallowedKeys.remove(key.direction)
            return Unmanaged.passUnretained(event)
        case .external(let display):
            swallowedKeys.insert(key.direction)
            let level = display.flatMap { viewModel.enqueueKeyboardAdjustment(key.direction, on: $0) }
            // Leave window work outside the event tap callback so it can return promptly.
            Task { [weak self] in
                guard let self, self.isEnabled, self.eventTap != nil else { return }
                if let display, let level {
                    self.hud.show(level: level, display: display)
                } else {
                    self.hud.showUnavailable(at: point)
                }
            }
            // An external target must never change the MacBook backlight.
            return nil
        }
    }

    private static func onlineScreens() -> [BrightnessKeyScreen] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).compactMap { id in
            guard let value = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
                  let uuid = UUID(uuidString: CFUUIDCreateString(nil, value) as String) else { return nil }
            return BrightnessKeyScreen(uuid: uuid, frame: CGDisplayBounds(id), isBuiltIn: CGDisplayIsBuiltin(id) != 0)
        }
    }
}

@MainActor
private final class BrightnessKeyHUD {
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    func show(level: Int, display: DisplayInfo) {
        guard let screen = NSScreen.screens.first(where: { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return false }
            return UUID(uuidString: CFUUIDCreateString(nil, uuid) as String) == display.systemUUID
        }) else { return }
        show(on: screen, title: display.label, level: level)
    }

    func showUnavailable(at point: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return false }
            return CGDisplayBounds(id).contains(point)
        }) else { return }
        show(on: screen, title: "Brightness unavailable · Refresh displays", level: nil)
    }

    func hide() {
        dismissTask?.cancel()
        panel?.orderOut(nil)
    }

    private func show(on screen: NSScreen, title: String, level: Int?) {
        if panel == nil {
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            self.panel = panel
        }
        guard let panel else { return }
        panel.contentView = NSHostingView(rootView: BrightnessHUDView(title: title, level: level))
        panel.setFrame(CGRect(x: screen.visibleFrame.midX - 145, y: screen.visibleFrame.minY + 70, width: 290, height: 100), display: true)
        panel.orderFrontRegardless()
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 1_300_000_000) } catch { return }
            self?.panel?.orderOut(nil)
        }
    }
}

private struct BrightnessHUDView: View {
    let title: String
    let level: Int?

    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Image(systemName: "sun.max.fill")
                Text(title).lineLimit(1)
                Spacer()
                if let level { Text("\(level)%").monospacedDigit() }
            }
            .font(.system(size: 13, weight: .medium))
            if let level { ProgressView(value: Double(level), total: 100).tint(.primary) }
        }
        .padding(20)
        .frame(width: 290, height: 100)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}
