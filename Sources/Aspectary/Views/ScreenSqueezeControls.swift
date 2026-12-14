import SwiftUI

struct ScreenSqueezeControls: View {
    @Bindable var squeeze: ScreenSqueeze
    var compact = false
    var dismissPanel: (() -> Void)? = nil
    var presets: StatusCardPresets? = nil

    private var hasChangesToApply: Bool {
        guard let appliedWidth = squeeze.appliedWidth else { return false }
        return appliedWidth != squeeze.width || squeeze.appliedVertical != squeeze.vertical
            || (!compact && squeeze.appliedCrop != squeeze.crop)
    }

    private var hasSavedAdjustments: Bool {
        squeeze.width != 75 || squeeze.vertical != 100 || squeeze.crop != 0
    }

    private var status: String {
        if squeeze.isPreparing { return "Applying…" }
        if squeeze.isInteractionPaused { return "Paused" }
        if squeeze.isOn { return squeeze.mouseNavigationActive ? "Active" : "Watch only" }
        return "Off"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            Toggle(isOn: Binding(get: { squeeze.isOn }, set: setEnabled)) {
                HStack(spacing: 11) {
                    Image(systemName: "display")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 38, height: 38)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Screen Squeeze").font(.system(size: 16, weight: .semibold))
                        Text(status).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                }
            }
            .toggleStyle(.switch)
            .accessibilityLabel("Mac Screen Squeeze")

            presets

            VStack(spacing: 10) {
                ScreenSqueezeSlider("Horizontal", icon: "arrow.left.and.right", accessibilityName: "Screen width percentage",
                                    value: $squeeze.width, range: ScreenSqueeze.widthRange, clickToEdit: compact,
                                    visible: squeeze.statusCardVisible)
                ScreenSqueezeSlider("Vertical", icon: "arrow.up.and.down", accessibilityName: "Screen height percentage",
                                    value: $squeeze.vertical, range: ScreenSqueeze.verticalRange, clickToEdit: compact,
                                    visible: squeeze.statusCardVisible)
                if !compact {
                    ScreenSqueezeSlider("Crop per edge", icon: "crop", accessibilityName: "Screen crop percentage",
                                        value: $squeeze.crop, range: ScreenSqueeze.cropRange)
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            .disabled(squeeze.isPreparing)

            if hasChangesToApply && !squeeze.isPreparing {
                Button(action: { apply(preview: false) }) {
                    Label("Apply Changes", systemImage: "checkmark")
                        .frame(maxWidth: .infinity, minHeight: 22)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }

            if let message = squeeze.message {
                Label(message, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if squeeze.canWatchWithoutMapping {
                Button {
                    squeeze.watchWithoutMapping()
                    if squeeze.isOn { dismissPanel?() }
                } label: {
                    Label("Watch Without Mouse Mapping", systemImage: "play.rectangle")
                        .frame(maxWidth: .infinity, minHeight: 22)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            if squeeze.mousePermissionRequired {
                Button("Open Accessibility Settings", systemImage: "accessibility") {
                    dismissPanel?()
                    squeeze.openMousePermissionSettings()
                }
                .buttonStyle(.link)
            }

            if !compact {
                if squeeze.mouseNavigationActive && !squeeze.isInteractionPaused {
                    Stepper("Chrome click offset: \(squeeze.chromeOffset, format: .number) pt",
                            value: $squeeze.chromeOffset, in: -24...24, step: 1)
                    Button("Align Mouse", systemImage: "scope") { squeeze.alignMouse() }
                }
                HStack {
                    Button("Preview", systemImage: "timer") { apply(preview: true) }
                        .disabled(squeeze.isPreparing)
                    Button("Reset", systemImage: "arrow.counterclockwise", action: reset)
                        .disabled(!hasSavedAdjustments || squeeze.isPreparing)
                }
                .controlSize(.small)
            }
        }
        .padding(compact ? 0 : 16)
        .frame(width: compact ? nil : Self.panelWidth)
    }

    static let panelWidth: CGFloat = 372

    private func setEnabled(_ enabled: Bool) {
        squeeze.setEnabled(enabled)
        if !enabled || squeeze.isOn { dismissPanel?() }
    }

    private func apply(preview: Bool) {
        squeeze.start(preview: preview)
        if squeeze.isOn { dismissPanel?() }
    }

    private func reset() {
        squeeze.clearCalibration()
        squeeze.width = 75
        squeeze.vertical = 100
        squeeze.crop = 0
    }
}

private struct ScreenSqueezeSlider: View {
    let title: String
    let icon: String
    let accessibilityName: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let clickToEdit: Bool
    let visible: Bool
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool
    private let percentageFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))

    init(_ title: String, icon: String, accessibilityName: String, value: Binding<Double>, range: ClosedRange<Double>,
         clickToEdit: Bool = false, visible: Bool = true) {
        self.title = title
        self.icon = icon
        self.accessibilityName = accessibilityName
        _value = value
        self.range = range
        self.clickToEdit = clickToEdit
        self.visible = visible
    }

    private var boundedValue: Binding<Double> {
        Binding(get: { value }, set: { proposed in
            guard proposed.isFinite else { return }
            value = min(max(proposed, range.lowerBound), range.upperBound)
        })
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Label(title, systemImage: icon)
                    .font(.callout.weight(.medium))
                    .accessibilityHidden(true)
                Spacer()
                if clickToEdit && editing {
                    TextField("Value", text: $draft)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 48)
                        .focused($focused)
                        .accessibilityLabel("\(title) exact percentage")
                        .onAppear { focused = true }
                        .onSubmit(commit)
                    Button("Set \(title.lowercased()) percentage", systemImage: "checkmark", action: commit)
                        .labelStyle(.iconOnly)
                        .controlSize(.small)
                } else if clickToEdit {
                    Button {
                        draft = value.formatted(percentageFormat)
                        editing = true
                    } label: {
                        Text(value, format: percentageFormat)
                            .monospacedDigit()
                            .frame(minWidth: 32)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Edit \(title.lowercased()) percentage")
                    .accessibilityValue(value.formatted(percentageFormat))
                } else {
                    TextField("Value", value: boundedValue, format: percentageFormat)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 48)
                        .accessibilityLabel("\(title) exact percentage")
                }
                Text("%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Slider(value: Binding(get: { value }, set: { boundedValue.wrappedValue = $0.rounded() }), in: range)
                .accessibilityLabel(accessibilityName)
        }
        .controlSize(.regular)
        .onChange(of: visible) { _, visible in
            if clickToEdit && !visible { editing = false }
        }
    }

    private func commit() {
        guard editing else { return }
        editing = false
        if draft != value.formatted(percentageFormat), let parsed = try? percentageFormat.parseStrategy.parse(draft) {
            boundedValue.wrappedValue = parsed
        }
    }
}
