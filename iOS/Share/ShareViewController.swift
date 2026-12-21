import UIKit
import SwiftUI
import UniformTypeIdentifiers

/// Emerson in other apps' share sheets: text, a web address or pictures go
/// into the app's Inbox the next time it opens.
final class ShareViewController: UIViewController {
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        label.text = "Getting ready…"
        label.font = .preferredFont(forTextStyle: .headline)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                                     label.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
        Task { await save() }
    }

    private func save() async {
        var title: String?, text: [String] = [], url: URL?, pictures: [Data] = []
        for item in (extensionContext?.inputItems as? [NSExtensionItem]) ?? [] {
            if title == nil, let t = item.attributedTitle?.string ?? item.attributedContentText?.string.split(separator: "\n").first.map(String.init), !t.isEmpty { title = t }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let value = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) {
                    if let u = value as? URL, !u.isFileURL { url = url ?? u }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
                          let value = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier) {
                    var image: UIImage?
                    if let u = value as? URL { image = UIImage(contentsOfFile: u.path) }
                    else if let i = value as? UIImage { image = i }
                    else if let d = value as? Data { image = UIImage(data: d) }
                    if let data = image?.jpegData(compressionQuality: 0.85) { pictures.append(data) }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let value = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    text.append(value)
                }
            }
        }
        let words = text.joined(separator: "\n\n")
        guard !words.isEmpty || url != nil || !pictures.isEmpty else {
            label.text = "Nothing here Emerson can keep."
            try? await Task.sleep(for: .milliseconds(1800))
            extensionContext?.completeRequest(returningItems: nil)
            return
        }
        label.removeFromSuperview()
        let sheet = ShareSheet(title: Captures.ownTitle(title, text: words) ?? "", summary: words.isEmpty ? (url?.host() ?? "\(pictures.count) picture(s)") : String(words.prefix(160)),
                               index: Captures.index()) { [weak self] chosen, name in
            guard let self else { return }
            if let chosen {
                let kept = Captures.leave(title: name.isEmpty ? nil : name, text: words, url: url, pictures: pictures, destination: chosen)
                if kept { Captures.lastDestination = chosen }
                self.finish(kept ? nil : "Couldn't save to Emerson.")
            } else { self.extensionContext?.cancelRequest(withError: NSError(domain: "Emerson", code: 0)) }
        }
        let host = UIHostingController(rootView: sheet)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    private func finish(_ problem: String?) {
        guard let problem else { extensionContext?.completeRequest(returningItems: nil); return }
        let alert = UIAlertController(title: problem, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.extensionContext?.completeRequest(returningItems: nil) })
        present(alert, animated: true)
    }
}

/// The sheet: what is being kept, a name for it, and where it goes.
private struct ShareSheet: View {
    @State var title: String
    let summary: String
    let index: Captures.Index
    let done: (String?, String) -> Void
    @State private var chosen = Captures.lastDestination

    var body: some View {
        NavigationStack {
            Form {
                Section { Text(summary).lineLimit(4).foregroundStyle(.secondary) }
                Section("Name") { TextField("Optional", text: $title) }
                Section("Save to") {
                    Picker("Where", selection: $chosen) {
                        Text("Inbox").tag("inbox")
                        Text("Today's note").tag("today")
                        if !index.folders.isEmpty {
                            Section("New note in") { ForEach(index.folders, id: \.key) { Text($0.name).tag($0.key) } }
                        }
                        if !index.notes.isEmpty {
                            Section("Add to a note") { ForEach(index.notes, id: \.key) { Text($0.name).tag($0.key) } }
                        }
                    }
                    .pickerStyle(.menu)
                }
            }
            .navigationTitle("Emerson")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(nil, "") } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { done(chosen, title) }.bold() }
            }
        }
    }
}
