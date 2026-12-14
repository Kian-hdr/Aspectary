import SwiftUI

struct DisplayCorrectionToggle: View {
    let session: ProjectorSession

    var body: some View {
        Toggle("Display Correction", isOn: Binding(
            get: { session.selectedCorrectionIsOn },
            set: { requested in
                if requested != session.selectedCorrectionIsOn {
                    session.toggleHardwareCorrection()
                }
            }
        ))
        .disabled(!session.canToggleCorrection)
    }
}
