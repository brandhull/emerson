import SwiftUI

/// Record an audio note: the + menu's "Audio Note" and the wide window's button.
struct VoiceSheet: View {
    @EnvironmentObject var store: NoteStore
    var body: some View { VoiceSheetBody(store: store) }
}

private struct VoiceSheetBody: View {
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var store: NoteStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var flow: VoiceFlow

    init(store: NoteStore) { _flow = StateObject(wrappedValue: VoiceFlow(store: store)) }

    var body: some View {
        let palette = look.palette
        SheetFrame(title: "Audio Note", confirm: nil) {
            Section {
                VoiceRecordView(flow: flow, accent: palette.accent, text: palette.text, secondary: palette.secondary,
                                open: { path in dismiss(); nav.open(.note(path)) },
                                close: { dismiss() })
            }
            .listRowBackground(Color.clear)
            Section {
                NavigationLink("Voicenote Settings") {
                    Form { VoiceSettingsFields(retry: { await VoiceUploads.run(store: store) }) }
                        .navigationTitle("Voicenotes")
                }
            }
        }
        .interactiveDismissDisabled(flow.stage == .recording)
    }
}
