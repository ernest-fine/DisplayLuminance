import AppKit
import SwiftUI

private enum AppAppearance: String, CaseIterable {
    case system
    case light
    case dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
@MainActor
struct DisplayLuminanceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel: DisplayLuminanceViewModel
    @StateObject private var brightnessKeys: BrightnessKeyController
    @AppStorage("appAppearance") private var appearance = AppAppearance.dark

    init() {
        let model = DisplayLuminanceViewModel()
        let keys = BrightnessKeyController(viewModel: model)
        _viewModel = StateObject(wrappedValue: model)
        _brightnessKeys = StateObject(wrappedValue: keys)
        Task {
            keys.start()
            await model.refresh()
            model.startObservingBrightness()
        }
    }

    var body: some Scene {
        Window("Display Luminance", id: "brightness") {
            ContentView(viewModel: viewModel, brightnessKeys: brightnessKeys)
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 860, height: 510)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .toolbar) {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { option in
                        Text(option.rawValue.capitalized)
                            .tag(option)
                    }
                }
                .pickerStyle(.menu)
            }
        }

        MenuBarExtra {
            BrightnessMenu(viewModel: viewModel)
        } label: {
            Label(viewModel.menuBarBrightness, systemImage: "sun.max")
                .labelStyle(.titleAndIcon)
                .accessibilityLabel("Display brightness")
                .accessibilityValue(viewModel.menuBarAccessibilityValue)
        }
    }
}

private struct BrightnessMenu: View {
    @ObservedObject var viewModel: DisplayLuminanceViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if viewModel.displays.isEmpty {
            Text(viewModel.activity == .refreshing ? "Looking for displays…" : "Brightness unavailable")
        } else {
            ForEach(viewModel.displays) { reading in
                let level = reading.level.map { "\($0)%" } ?? "Unavailable"
                Text("\(viewModel.displayName(for: reading.display))   \(level)")
            }
        }
        Divider()
        Button("Open Display Luminance") {
            openWindow(id: "brightness")
            if #available(macOS 14, *) {
                NSApp.activate()
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}
