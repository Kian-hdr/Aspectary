import SwiftUI

struct StatusCardPresets: View {
    let squeeze: ScreenSqueeze
    let calibratedPresets: [ScreenSqueezePreset]
    let dismissPanel: () -> Void

    @State private var namingPreset = false
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    private var presets: [ScreenSqueezePreset] { calibratedPresets + squeeze.presets }

    private var currentPreset: ScreenSqueezePreset? {
        presets.first { $0.id == squeeze.selectedPresetID && squeeze.matchesPreset($0) }
            ?? presets.first(where: squeeze.matchesPreset)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Menu {
                ForEach(presets) { preset in
                    Button {
                        squeeze.usePreset(preset)
                        if squeeze.isOn { dismissPanel() }
                    } label: {
                        if preset.id == currentPreset?.id {
                            Label(preset.name, systemImage: "checkmark")
                        } else {
                            Text(preset.name)
                        }
                    }
                }
                if !presets.isEmpty { Divider() }
                Button("Save Current as Preset…", systemImage: "plus") {
                    namingPreset = true
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(.secondary)
                    Text("Preset").fontWeight(.medium)
                    Spacer(minLength: 8)
                    Text(currentPreset?.name ?? "Current Settings")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 23)
            }
            .menuStyle(.borderedButton)
            .controlSize(.large)
            .accessibilityLabel("Preset")
            .accessibilityValue(currentPreset?.name ?? "Current Settings")
            .disabled(squeeze.isPreparing)

            if namingPreset {
                HStack(spacing: 7) {
                    TextField("Preset name", text: $name)
                        .focused($nameFocused)
                        .onAppear { nameFocused = true }
                        .onSubmit(save)
                    Button("Save", action: save)
                        .buttonStyle(.borderedProminent)
                        .disabled(!squeeze.canSavePreset(named: name))
                    Button("Cancel", systemImage: "xmark", action: cancel)
                        .labelStyle(.iconOnly)
                        .help("Cancel")
                }
            }
        }
        .onChange(of: squeeze.statusCardVisible) { _, visible in
            if !visible { cancel() }
        }
    }

    private func save() {
        guard squeeze.canSavePreset(named: name) else { return }
        squeeze.savePreset(named: name)
        cancel()
    }

    private func cancel() {
        nameFocused = false
        namingPreset = false
        name = ""
    }
}
