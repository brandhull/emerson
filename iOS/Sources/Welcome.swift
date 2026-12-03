import SwiftUI

/// The first screen: which notes to show. Also shown while a folder in iCloud
/// Drive is being downloaded.
struct Welcome: View {
    @EnvironmentObject var session: Session
    @EnvironmentObject var look: Look
    @State private var choosing = false

    var body: some View {
        let palette = look.palette
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            Image(systemName: "leaf").font(.system(size: 44, weight: .light)).foregroundStyle(palette.accent)
                .padding(.bottom, 18)
            Text("Emerson").font(Typo.largeTitle.bold()).foregroundStyle(palette.text)
            switch session.stage {
            case .preparing(let done, let total):
                Text(total == 0 ? "Opening your notes…" : "Getting your notes from iCloud…")
                    .font(Typo.body).foregroundStyle(palette.secondary).padding(.top, 8)
                if total > 0 {
                    ProgressView(value: Double(done), total: Double(max(total, 1))).padding(.top, 20)
                    Text("\(done) of \(total)").font(Typo.footnote.monospacedDigit()).foregroundStyle(palette.secondary)
                        .padding(.top, 6)
                    Button { session.openNow() } label: {
                        Text("Open Now").font(Typo.body.weight(.medium)).foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.plain).padding(.top, 20)
                } else {
                    ProgressView().padding(.top, 20)
                }
            default:
                Text("Choose the folder your notes are in. For the Mac and this device to share notes, pick the Emerson folder in iCloud Drive.")
                    .font(Typo.body).foregroundStyle(palette.secondary).padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)
                Button { choosing = true } label: {
                    Text("Choose Your Notes Folder").font(Typo.body.weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(palette.accent, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain).padding(.top, 28)
                Button { session.useInvented() } label: {
                    Text("Try It With Invented Notes").font(Typo.body.weight(.medium)).foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.plain).padding(.top, 6)
                Text("Invented notes are a made-up set kept on this device only. Your own notes aren't touched.")
                    .font(Typo.footnote).foregroundStyle(palette.secondary)
                if let problem = session.problem {
                    Text(problem).font(Typo.subheadline).foregroundStyle(palette.late).padding(.top, 14)
                }
            }
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.background.ignoresSafeArea())
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): session.choose(url)
            case .failure(let error): session.problem = error.localizedDescription
            }
        }
    }
}
