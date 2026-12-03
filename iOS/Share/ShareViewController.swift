import UIKit
import UniformTypeIdentifiers

/// Emerson in other apps' share sheets: text, a web address or pictures go
/// into the app's Inbox the next time it opens.
final class ShareViewController: UIViewController {
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        label.text = "Saving to Emerson…"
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
        let kept = (!words.isEmpty || url != nil || !pictures.isEmpty)
            && Captures.leave(title: title, text: words, url: url, pictures: pictures)
        label.text = kept ? "Saved. It will be in Emerson's Inbox." : "Couldn't save to Emerson."
        try? await Task.sleep(for: .milliseconds(kept ? 900 : 2000))
        extensionContext?.completeRequest(returningItems: nil)
    }
}
