import SwiftUI

/// In Settings: paste the setup code once per device.
struct PublicLinkSettings: View {
    @State private var saved = WebShare.saved
    @State private var code = ""
    @State private var problem: String?

    var body: some View {
        Section("Public links") {
            if let saved {
                LabeledContent("Pages open at", value: saved.base)
                Button("Remove the Setup") { WebShare.saved = nil; self.saved = nil }
            } else {
                TextField("Setup code", text: $code)
                Button("Save") {
                    if let setup = WebShare.setup(fromCode: code) { WebShare.saved = setup; saved = setup; code = ""; problem = nil }
                    else { problem = "That isn't a setup code. Share/deploy.sh prints it." }
                }
                .disabled(code.isEmpty)
                if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
                Text("Run Share/deploy.sh once to set up the hosting in your AWS account. Each device needs the code once.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
