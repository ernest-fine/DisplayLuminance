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
        _viewModel = StateObject(wrappedValue: model)
        _brightnessKeys = StateObject(wrappedValue: BrightnessKeyController(viewModel: model))
    }

    var body: some Scene {
        Window("Display Luminance", id: "brightness") {
            ContentView(viewModel: viewModel, brightnessKeys: brightnessKeys)
                .task { brightnessKeys.start() }
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 860, height: 410)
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
    }
}
