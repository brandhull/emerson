import SwiftUI

// The screens for sending audio to Transistor (see `Transistor.swift`). Not in the public edition.

/// On the record screen: whether the audio goes to Transistor, and which show.
struct TransistorDestination: View {
    @ObservedObject var flow: VoiceFlow
    let text: Color
    let secondary: Color

    var body: some View {
        if flow.canSend {
            VStack(spacing: 8) {
                Toggle("Transistor", isOn: $flow.sendToTransistor).toggleStyle(.switch).foregroundStyle(text)
                if flow.sendToTransistor {
                    Picker("Show", selection: $flow.showID) {
                        ForEach(VoiceSettings.shows) { Text($0.title).tag($0.id) }
                    }
                    .foregroundStyle(text)
                    Text(VoiceSettings.publishNow ? "Published right away." : "Kept as a draft in Transistor.")
                        .font(.footnote).foregroundStyle(secondary)
                }
            }
            .frame(maxWidth: 320)
        } else {
            Text("To send audio to Transistor, add your key and choose a show in Settings.")
                .font(.footnote).foregroundStyle(secondary).multilineTextAlignment(.center)
        }
    }
}

/// The Transistor rows among the Voice settings.
struct TransistorSettingsFields: View {
    let store: NoteStore
    @State private var key = VoiceSettings.apiKey
    @State private var publish = VoiceSettings.publishNow
    @State private var send = VoiceSettings.sendToTransistor
    @State private var shows = VoiceSettings.shows
    @State private var show = VoiceSettings.showID
    @State private var loading = false
    @State private var problem: String?
    @State private var waiting = VoiceQueue.standard.load().count

    var body: some View {
        Group {
            Toggle("Send audio to Transistor", isOn: $send).onChange(of: send) { _, new in VoiceSettings.sendToTransistor = new }
            SecureField("Transistor API key", text: $key)
                .onChange(of: key) { _, new in VoiceSettings.apiKey = new }
            Button {
                Task { await loadShows() }
            } label: {
                HStack { Text("Load Shows"); if loading { ProgressView().controlSize(.small) } }
            }
            .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || loading)
            if !shows.isEmpty {
                Picker("Show", selection: $show) {
                    if !shows.contains(where: { $0.id == show }) { Text("Choose a show").tag("") }
                    ForEach(shows) { Text($0.title).tag($0.id) }
                }
                .onChange(of: show) { _, new in VoiceSettings.showID = new }
            }
            Toggle("Publish right away (otherwise a draft)", isOn: $publish).onChange(of: publish) { _, new in VoiceSettings.publishNow = new }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            if waiting > 0 {
                Button("Retry \(waiting) waiting upload\(waiting == 1 ? "" : "s")") { Task { waiting = await VoiceUploads.run(store: store) } }
            }
        }
    }

    private func loadShows() async {
        loading = true
        defer { loading = false }
        do {
            let found = try await TransistorAPI(apiKey: VoiceSettings.apiKey).listShows()
            VoiceSettings.shows = found
            shows = found
            if !found.contains(where: { $0.id == show }) { show = found.first?.id ?? ""; VoiceSettings.showID = show }
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}
