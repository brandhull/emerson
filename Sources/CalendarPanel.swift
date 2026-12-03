import AppKit
import EventKit
import SwiftUI

/// Puts time for a note or task on one of the calendars set up on this Mac.
/// The event is made once; nothing keeps the two in step afterwards.
struct CalendarPanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let path: String
    @State private var title: String
    @State private var access = EKEventStore.authorizationStatus(for: .event)
    @State private var calendars: [EKCalendar] = []
    @AppStorage("eventCalendar") private var calendarID = ""
    @AppStorage("eventLength") private var length = 30
    @State private var day: String
    @State private var month: String
    @State private var time: Date

    private static let events = EKEventStore()
    private static let lengths = [15, 30, 45, 60, 90, 120, 180]

    init(palette: Palette, path: String, title: String) {
        self.palette = palette
        self.path = path
        _title = State(initialValue: title)
        let next = Day.nextHalfHour()
        _day = State(initialValue: next.day)
        _month = State(initialValue: Day.month(next.day))
        _time = State(initialValue: Day.time(next.day, minutes: next.minutes) ?? Date())
    }

    var body: some View {
        PanelCard(palette: palette, width: 380) {
            HStack {
                Text("Add to Calendar").font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.text)
                Spacer()
                Button { window.panel = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(palette.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Cancel adding to calendar")
            }
            .padding(.horizontal, 18).frame(height: 50)
            Rectangle().fill(palette.border).frame(height: 0.5)
            VStack(spacing: 12) {
                switch access {
                case .fullAccess: form
                case .notDetermined:
                    note("Emerson needs access to your calendars to list them and add events.")
                    Button("Allow Calendar Access…") { ask() }.buttonStyle(.borderedProminent)
                default:
                    note("Calendar access is off. Turn on full access for Emerson in System Settings, under Privacy & Security, Calendars.")
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                    }
                }
            }
            .padding(18)
        }
        .onAppear { load() }
        // Access may be granted in System Settings while this is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            access = EKEventStore.authorizationStatus(for: .event)
            load()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(palette.text)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var form: some View {
        TextField("Event title", text: $title).textFieldStyle(.roundedBorder)
        Picker("Calendar", selection: $calendarID) {
            ForEach(calendars, id: \.calendarIdentifier) { calendar in
                Text("\(calendar.title)  (\(calendar.source.title))").tag(calendar.calendarIdentifier)
            }
        }
        MonthCalendar(month: $month, selected: day, palette: palette) { day = $0 }
        HStack {
            DatePicker("Start", selection: $time, displayedComponents: .hourAndMinute)
                .fixedSize()
            Spacer()
            Picker("Length", selection: $length) {
                ForEach(Self.lengths, id: \.self) { minutes in
                    Text(minutes < 60 ? "\(minutes) min" : "\(minutes % 60 == 0 ? "\(minutes / 60)" : "1.5") hr").tag(minutes)
                }
            }
            .fixedSize()
        }
        .foregroundStyle(palette.text)
        Text("\(Day.format(day, "EEEE, MMMM d")). Later changes here and in the calendar stay separate.")
            .font(.system(size: 11)).foregroundStyle(palette.secondary)
        Button("Add Event") { add() }
            .buttonStyle(.borderedProminent)
            .disabled(calendars.isEmpty || title.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func ask() {
        Self.events.requestFullAccessToEvents { _, _ in
            DispatchQueue.main.async {
                access = EKEventStore.authorizationStatus(for: .event)
                load()
            }
        }
    }

    /// The calendars that take new events, keeping the last one used.
    private func load() {
        guard access == .fullAccess else { return }
        calendars = Self.events.calendars(for: .event).filter(\.allowsContentModifications)
            .sorted { ($0.source.title, $0.title) < ($1.source.title, $1.title) }
        if !calendars.contains(where: { $0.calendarIdentifier == calendarID }) {
            calendarID = Self.events.defaultCalendarForNewEvents?.calendarIdentifier
                ?? calendars.first?.calendarIdentifier ?? ""
        }
    }

    private func add() {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        guard let calendar = calendars.first(where: { $0.calendarIdentifier == calendarID }),
              let start = Day.time(day, minutes: (clock.hour ?? 0) * 60 + (clock.minute ?? 0)) else { return }
        let event = EKEvent(eventStore: Self.events)
        event.calendar = calendar
        event.title = title.trimmingCharacters(in: .whitespaces)
        event.startDate = start
        event.endDate = start.addingTimeInterval(Double(length) * 60)
        if let id = store.pages[path]?.noteID, let link = URL(string: "emerson://note/\(id)") {
            event.url = link
            event.notes = "Open in Emerson: \(link.absoluteString)"
        }
        do {
            try Self.events.save(event, span: .thisEvent)
            window.panel = nil
            window.notice = Notice(text: "Added to \(calendar.title), \(Day.format(day, "MMM d")) at \(start.formatted(date: .omitted, time: .shortened))")
        } catch {
            window.notice = Notice(text: error.localizedDescription)
        }
    }
}
