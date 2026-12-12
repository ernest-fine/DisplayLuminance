import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import SwiftUI

@MainActor
final class BrightnessKeyController: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var status: Status = .off

    enum Status {
        case off
        case needsPermission
        case active
        case unavailable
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
        Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                guard let self, self.isEnabled else { return }
                self.viewModel.setExternalGroup(ExternalBrightnessGroup.current())
                guard self.viewModel.usesNativeExternalControls else { return }
                Task { await self.viewModel.synchronizeNativeExternalBrightness() }
            }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                self.viewModel.setExternalGroup(self.isEnabled ? ExternalBrightnessGroup.current() : nil)
                self.viewModel.cancelKeyboardAdjustments()
                Task { await self.viewModel.refresh() }
            }
            .store(in: &subscriptions)
        updateEventTap()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: "cursorBrightnessKeysEnabled")
        viewModel.setExternalGroup(enabled ? ExternalBrightnessGroup.current() : nil)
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
        let externalGroup = ExternalBrightnessGroup.current()
        viewModel.setExternalGroup(externalGroup)
        if let externalGroup {
            // macOS handles keys natively where available. The brightness observer follows its changes.
            guard !viewModel.usesNativeExternalControls,
                  let level = viewModel.enqueueKeyboardAdjustment(key.direction, for: .external(externalGroup)) else {
                swallowedKeys.remove(key.direction)
                return Unmanaged.passUnretained(event)
            }
            swallowedKeys.insert(key.direction)
            Task { [weak self] in
                guard let self, self.isEnabled, self.eventTap != nil else { return }
                self.hud.showExternalGroup(level: level)
            }
            return nil
        }
        let point = NSEvent.mouseLocation
        let target = BrightnessKeyRouting.target(at: point, screens: Self.currentScreens(), displays: viewModel.displays)
        swallowedKeys.insert(key.direction)
        let level = target.flatMap { viewModel.enqueueKeyboardAdjustment(key.direction, for: $0) }
        // Leave window work outside the event tap callback so it can return promptly.
        Task { [weak self] in
            guard let self, self.isEnabled, self.eventTap != nil else { return }
            guard let target, let level else {
                self.hud.showUnavailable(at: point)
                return
            }
            switch target {
            case .builtIn(let display):
                self.hud.show(level: level, display: display, at: point)
            case .external:
                self.hud.showExternalGroup(level: level, at: point)
            }
        }
        // Fall-through would let macOS choose another display independently of the pointer.
        return nil
    }

    private static func currentScreens() -> [BrightnessKeyScreen] {
        func display(_ id: CGDirectDisplayID) -> BrightnessKeyScreen.Display {
            BrightnessKeyScreen.Display(id: id, uuid: displayUUID(for: id), isBuiltIn: CGDisplayIsBuiltin(id) != 0)
        }

        return NSScreen.screens.compactMap { screen in
            guard let id = screen.displayID else { return nil }
            let mirrorSourceID = CGDisplayMirrorsDisplay(id)
            let mirrorSource = mirrorSourceID == kCGNullDirectDisplay ? nil : display(mirrorSourceID)
            return BrightnessKeyScreen(frame: screen.frame, display: display(id), mirrorSource: mirrorSource)
        }
    }
}

@MainActor
private final class BrightnessKeyHUD {
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    func show(level: Int, display: DisplayInfo, at point: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
        show(on: screen, title: display.label, level: level)
    }

    func showUnavailable(at point: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
        show(on: screen, title: "Brightness unavailable", level: nil)
    }

    func showExternalGroup(level: Int, at point: CGPoint? = nil) {
        guard let screen = NSScreen.screens.first(where: { screen in
            point.map { screen.frame.contains($0) } ?? true
        }) else { return }
        show(on: screen, title: "External displays", level: level)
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
        let size = BrightnessHUDView.size
        let origin = CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 72)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 1_300_000_000) } catch { return }
            self?.panel?.orderOut(nil)
        }
    }
}

private struct BrightnessHUDView: View {
    static let size = CGSize(width: 288, height: 100)
    private let recovery = "Click Refresh in Display Luminance."
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let title: String
    let level: Int?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: level == nil ? "exclamationmark.circle" : "sun.max.fill")
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let level {
                    Spacer(minLength: 0)
                    Text("\(level)%")
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            .font(.headline)
            if let level {
                ProgressView(value: Double(level), total: 100).tint(.primary)
            } else {
                Text(recovery).font(.callout)
            }
        }
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16)
            if reduceTransparency {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            } else {
                shape.fill(.regularMaterial)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(level.map { "\($0) percent" } ?? recovery)
    }
}
