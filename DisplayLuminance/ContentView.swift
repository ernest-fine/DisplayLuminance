import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: DisplayLuminanceViewModel
    @ObservedObject var brightnessKeys: BrightnessKeyController
    @State private var displayBounds: [UUID: CGRect] = [:]

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 704
            let inset = compact ? BrightnessSpacing.section : BrightnessSpacing.window
            ScrollView {
                VStack(alignment: .leading, spacing: inset) {
                    header
                    displayControls(compact: compact)
                }
                .frame(maxWidth: 984)
                .padding(inset)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minWidth: 320, minHeight: 340)
        .background(BrightnessPalette.window)
        .foregroundStyle(BrightnessPalette.text)
        .task {
            displayBounds = DisplayArrangement.onlineBounds()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displayBounds = DisplayArrangement.onlineBounds()
        }
    }

    // A monitor name or an error message can wrap without changing the column layout.
    @ViewBuilder
    private func displayControls(compact: Bool) -> some View {
        let hasGroup = viewModel.externalDisplays.count > 1
        let layout = compact
            ? AnyLayout(VStackLayout(spacing: BrightnessSpacing.section))
            : AnyLayout(HStackLayout(alignment: .top, spacing: BrightnessSpacing.section))
        layout {
            if hasGroup {
                AllDisplaysCard(viewModel: viewModel, displayBounds: displayBounds)
            }
            DisplayListCard(viewModel: viewModel, wideRows: !compact && !hasGroup)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: BrightnessSpacing.control) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    title
                    Spacer(minLength: BrightnessSpacing.section)
                    brightnessKeyToggle
                }
                VStack(alignment: .leading, spacing: BrightnessSpacing.control) {
                    title
                    brightnessKeyToggle
                }
            }

            switch brightnessKeys.status {
            case .needsPermission:
                Text("Brightness keys need permission. In Privacy & Security, allow Display Luminance under Accessibility or Device Control and Data Access.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Privacy & Security…") { brightnessKeys.openAccessibilitySettings() }
                    .buttonStyle(BrightnessButtonStyle())
            case .unavailable:
                Text("Brightness keys are unavailable. Display Luminance will try again automatically.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            case .off, .active:
                EmptyView()
            }
        }
    }

    private var brightnessKeyToggle: some View {
        Toggle("Use keyboard brightness keys", isOn: Binding(
            get: { brightnessKeys.isEnabled },
            set: { brightnessKeys.setEnabled($0) }
        ))
        .toggleStyle(.switch)
        .font(.callout.weight(.medium))
        .fixedSize()
    }

    private var title: some View {
        Text("Brightness")
            .font(.system(size: 34, weight: .semibold, design: .rounded))
            .accessibilityAddTraits(.isHeader)
    }
}

private struct AllDisplaysCard: View {
    @ObservedObject var viewModel: DisplayLuminanceViewModel
    let displayBounds: [UUID: CGRect]

    var body: some View {
        VStack(alignment: .leading, spacing: BrightnessSpacing.section) {
            HStack {
                Text("External displays")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(viewModel.externalDisplays.count) connected")
                    .font(.callout)
                    .foregroundStyle(BrightnessPalette.secondary)
            }
            .frame(minHeight: 32)

            if !viewModel.hasUnknownLevels, let summary = viewModel.summary {
                HStack(spacing: BrightnessSpacing.row) {
                    brightnessReadout(summary)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .zIndex(1)
                    arrangement
                        .frame(minWidth: 0, maxWidth: 164)
                }
                .frame(height: 132)

                HStack(spacing: BrightnessSpacing.control) {
                    ForEach(BrightnessDirection.allCases, id: \.self) { direction in
                        if let destination = viewModel.groupDestination(direction) {
                            groupButton(direction, destination: destination)
                        }
                    }
                }
            } else {
                HStack(spacing: BrightnessSpacing.row) {
                    Text(viewModel.summary == nil ? "Brightness unavailable" : "Readings incomplete")
                        .font(.headline)
                        .foregroundStyle(BrightnessPalette.warmText)
                    arrangement.frame(maxWidth: 136)
                }
                .frame(height: 84)
                Text(viewModel.summary == nil
                     ? "Check the monitor connections, then click Refresh."
                     : "Click Refresh to check missing levels. You can adjust the other displays individually.")
                    .font(.callout)
                    .foregroundStyle(BrightnessPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(BrightnessSpacing.panel)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: BrightnessPalette.panelRadius))
        .background(BrightnessPalette.warmSurface, in: RoundedRectangle(cornerRadius: BrightnessPalette.panelRadius))
        .overlay {
            RoundedRectangle(cornerRadius: BrightnessPalette.panelRadius)
                .strokeBorder(BrightnessPalette.border)
                .allowsHitTesting(false)
        }
    }

    private var arrangement: some View {
        ScreenSpill(displays: viewModel.externalDisplays, displayBounds: displayBounds,
                    displayNumber: viewModel.displayNumber(for:))
    }

    private func brightnessReadout(_ summary: BrightnessSummary) -> some View {
        let mixed = summary.lowest != summary.highest
        let value = mixed ? "\(summary.lowest)–\(summary.highest)" : String(summary.lowest)
        let label = mixed ? "Brightness range" : "Current brightness"

        return VStack(alignment: .leading, spacing: BrightnessSpacing.small) {
            Text(label)
                .font(.callout)
                .foregroundStyle(BrightnessPalette.secondary)
            HStack(alignment: .firstTextBaseline, spacing: BrightnessSpacing.small) {
                Text(value)
                    .font(.system(size: mixed ? 44 : 56, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.45)
                Text("%")
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(BrightnessPalette.amber)
                    .fixedSize()
            }
            .foregroundStyle(BrightnessPalette.warmText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(mixed ? "\(summary.lowest) to \(summary.highest) percent" : "\(value) percent")
    }

    private func groupButton(_ direction: BrightnessDirection, destination: Int) -> some View {
        let verb = direction == .lower ? "Lower" : "Raise"
        return Button {
            Task { await viewModel.adjustAll(direction) }
        } label: {
            Text("\(verb) all to \(destination)%")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(BrightnessButtonStyle(warm: true))
        .accessibilityLabel("\(verb) all external displays to \(destination) percent")
        .disabled(!viewModel.canSetGroup(to: destination))
    }
}

private struct DisplayListCard: View {
    @ObservedObject var viewModel: DisplayLuminanceViewModel
    let wideRows: Bool
    @State private var showProgress = false

    var body: some View {
        VStack(alignment: .leading, spacing: BrightnessSpacing.section) {
            HStack(spacing: BrightnessSpacing.control) {
                Text(viewModel.externalDisplays.count > 1 ? "Individual displays" : "Displays")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if showProgress, let activity = viewModel.activity {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(activity == .refreshing ? "Looking for displays" : "Adjusting brightness")
                }
                Button {
                    Task { await viewModel.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.callout.weight(.medium))
                        .frame(minHeight: 32)
                }
                .buttonStyle(BrightnessButtonStyle())
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.isBusy)
            }
            .task(id: viewModel.isBusy) {
                showProgress = false
                guard viewModel.isBusy else { return }
                do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
                showProgress = true
            }

            if viewModel.displays.isEmpty {
                emptyState
            } else {
                VStack(spacing: BrightnessSpacing.row) {
                    ForEach(viewModel.displays) { reading in
                        if reading.id != viewModel.displays.first?.id {
                            Divider().overlay(BrightnessPalette.border)
                        }

                        DisplayBrightnessRow(reading: reading, viewModel: viewModel, wide: wideRows)
                    }
                }
            }
        }
        .padding(BrightnessSpacing.panel)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .background(BrightnessPalette.panel, in: RoundedRectangle(cornerRadius: BrightnessPalette.panelRadius))
        .overlay {
            RoundedRectangle(cornerRadius: BrightnessPalette.panelRadius)
                .strokeBorder(BrightnessPalette.border)
                .allowsHitTesting(false)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: BrightnessSpacing.control) {
            Image(systemName: viewModel.errorMessage == nil ? "display" : "exclamationmark.circle")
                .font(.system(size: 24))
                .accessibilityHidden(true)

            if viewModel.activity == .refreshing {
                Text("Looking for displays…")
            } else if let error = viewModel.errorMessage {
                Text("Couldn’t load displays")
                    .font(.headline)
                Text(error)
                    .font(.callout)
                    .textSelection(.enabled)
            } else {
                Text("No adjustable displays found")
                    .font(.headline)
                Text("Connect a display and click Refresh. For external monitors, check that DDC/CI is enabled.")
                    .font(.callout)
            }
        }
        .foregroundStyle(BrightnessPalette.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, BrightnessSpacing.row)
    }
}

private struct DisplayBrightnessRow: View {
    let reading: DisplayBrightness
    @ObservedObject var viewModel: DisplayLuminanceViewModel
    let wide: Bool

    private var name: String { viewModel.displayName(for: reading.display) }

    var body: some View {
        let layout = wide
            ? AnyLayout(HStackLayout(spacing: BrightnessSpacing.window))
            : AnyLayout(VStackLayout(alignment: .trailing, spacing: BrightnessSpacing.control))

        VStack(alignment: .leading, spacing: BrightnessSpacing.control) {
            layout {
                identity
                if let level = reading.level {
                    HStack(spacing: BrightnessSpacing.control) {
                        ForEach(BrightnessDirection.allCases, id: \.self) { direction in
                            stepButton(direction, from: level)
                        }
                    }
                }
            }

            if let failure = reading.failure {
                HStack(spacing: BrightnessSpacing.control) {
                    Label("Couldn’t set \(failure.destination)%", systemImage: "exclamationmark.circle")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(BrightnessPalette.amber)
                    Spacer(minLength: 0)
                    Button("Retry") {
                        Task { await viewModel.retry(reading.display) }
                    }
                    .buttonStyle(BrightnessButtonStyle())
                    .accessibilityLabel("Retry setting \(name) to \(failure.destination) percent")
                    .disabled(viewModel.isBusy)
                }
                Text(failure.message)
                    .font(.callout)
                    .foregroundStyle(BrightnessPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else if reading.level == nil && (reading.display.isBuiltIn || viewModel.externalDisplays.count < 2) {
                Text("Click Refresh to check this display again.")
                    .font(.callout)
                    .foregroundStyle(BrightnessPalette.secondary)
            }
        }
    }

    private var identity: some View {
        HStack(spacing: BrightnessSpacing.row) {
            MonitorThumbnail(intensity: reading.screenIntensity, warm: reading.usesWarmTint,
                             unavailable: reading.level == nil)

            Text(name)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let level = reading.level {
                Text("\(level)%")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .fixedSize()
            } else {
                Text("Unavailable")
                    .font(.callout)
                    .foregroundStyle(BrightnessPalette.secondary)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) brightness")
        .accessibilityValue(reading.spokenLevel)
    }

    private func stepButton(_ direction: BrightnessDirection, from level: Int) -> some View {
        let lowering = direction == .lower
        let verb = lowering ? "Lower" : "Raise"
        let target = direction.destination(from: level)

        return Button {
            Task { await viewModel.adjust(direction, on: reading.display) }
        } label: {
            Label("\(target)%", systemImage: lowering ? "arrow.down" : "arrow.up")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .frame(minWidth: 60, minHeight: 36)
        }
        .buttonStyle(BrightnessButtonStyle())
        .accessibilityLabel("\(verb) \(name) to \(target) percent")
        .disabled(viewModel.isBusy || target == level)
    }
}
