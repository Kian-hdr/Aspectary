import AppKit
import SwiftUI

struct AboutAspectaryView: View {
    @State private var showingLicense = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development Build"
    }

    private var license: String? {
        guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: nil) else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    var body: some View {
        Section("About") {
            LabeledContent("Aspectary", value: version)
            LabeledContent("Created by", value: "Kian Konrad")
            if let license {
                LabeledContent("License") {
                    Button(Bundle.main.object(forInfoDictionaryKey: "AspectaryLicenseName") as? String ?? "View License…") {
                        showingLicense = true
                    }
                }
                .sheet(isPresented: $showingLicense) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Aspectary License").font(.headline)
                        ScrollView {
                            Text(license)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        Button("Done") { showingLicense = false }
                            .keyboardShortcut(.defaultAction)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(20)
                    .frame(width: 510, height: 360)
                }
            }
        }
    }
}
