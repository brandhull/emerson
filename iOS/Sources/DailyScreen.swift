import SwiftUI

/// Where the app opens: the day picked, large, with arrows to step a day at a
/// time, its tasks and note, then the month, what is overdue and coming up, and
/// the notes worked on lately. A wide window puts those beside the day.
struct DailyScreen: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav

    var body: some View {
        let day = nav.day
        if nav.wide {
            HStack(alignment: .top, spacing: 0) {
                Column {
                    ScreenTitle(title: "Daily", gear: true) { TodayMark(day: day) }
                    DayHeading(day: day)
                    DaySection(day: day, focus: true, heading: false)
                    // Wide, what is overdue, coming up and recent sits under the day.
                    DailySide(day: day, showsMonth: false).padding(.top, 28)
                }
                Rectangle().fill(look.palette.divider.opacity(0.5)).frame(width: 0.5)
                ScrollView {
                    CalendarStrip(monthOnly: true).padding(20)
                }
                .frame(width: 330)
            }
        } else {
            Column {
                ScreenTitle(title: "Daily", gear: true) { TodayMark(day: day) }
                DayHeading(day: day)
                DaySection(day: day, focus: true, heading: false)
                DailySide(day: day).padding(.top, 8)
            }
        }
    }
}

/// In the title row: the word "Today" when today is shown, else the way back to it.
struct TodayMark: View {
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let day: String

    var body: some View {
        if day == Day.today {
            Text("Today").font(Typo.subheadline.weight(.medium)).foregroundStyle(look.palette.secondary)
                .accessibilityLabel("Showing today")
        } else {
            QuietButton(title: "Today", symbol: "arrow.uturn.backward") { nav.day = Day.today }
        }
    }
}

/// The day picked, in large type, with arrows to the day before and after.
struct DayHeading: View {
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let day: String

    var body: some View {
        let palette = look.palette
        let today = Day.today
        let near = Day.label(day, today: today)
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Day.format(day, "EEEE")).font(Typo.title2.weight(.bold)).foregroundStyle(palette.text)
                HStack(spacing: 6) {
                    Text(Day.format(day, "MMMM d, yyyy")).foregroundStyle(palette.secondary)
                    // On today the word "Today" is up in the title row, so it isn't said twice.
                    if ["Tomorrow", "Yesterday"].contains(near) {
                        Text(near).fontWeight(.semibold).foregroundStyle(palette.secondary)
                    }
                }
                .font(Typo.subheadline)
            }
            Spacer(minLength: 0)
            arrow("chevron.left", "Previous day", -1)
            arrow("chevron.right", "Next day", 1)
        }
        .padding(.top, 6).padding(.bottom, 14)
    }

    private func arrow(_ symbol: String, _ label: String, _ by: Int) -> some View {
        Button { nav.day = Day.adding(by, to: day) } label: {
            Image(systemName: symbol).font(Typo.subheadline.weight(.semibold)).foregroundStyle(look.palette.secondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Under the day (or beside it): the month, overdue and coming-up tasks, recent notes, the Inbox.
struct DailySide: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let day: String
    var showsMonth = true

    var body: some View {
        let palette = look.palette
        let today = Day.today
        // Today's own list already holds what is overdue.
        let late = day == today ? [] : store.dueTasks.filter { $0.due < today }.sorted { $0.due < $1.due }
        let soon = store.dueTasks.filter { $0.due > today && $0.due <= Day.adding(7, to: today) && $0.due != day }
            .sorted { ($0.due, $0.path, $0.index) < ($1.due, $1.path, $1.index) }
        let recent = store.pages.values
            .filter { $0.parent == nil && store.dailyDay(of: $0.path) == nil && !store.isTemplate($0.path) && !$0.unreadable }
            .sorted { $0.modified > $1.modified }.prefix(6)
        let inbox = store.pages.values.filter { $0.path.hasPrefix(store.root + "/Inbox/") && $0.parent == nil }.count
        VStack(alignment: .leading, spacing: 0) {
            if showsMonth { CalendarStrip(monthOnly: true) }
            if !late.isEmpty {
                GroupLabel(words: "Overdue (\(late.count))")
                ForEach(late.prefix(6)) { TaskRow(path: $0.path, index: $0.index, text: $0.text, due: $0.due) }
            }
            if !soon.isEmpty {
                GroupLabel(words: "Coming Up")
                ForEach(soon.prefix(8)) { TaskRow(path: $0.path, index: $0.index, text: $0.text, due: $0.due) }
            }
            if !recent.isEmpty {
                GroupLabel(words: "Recent Notes")
                ForEach(Array(recent), id: \.path) { NoteRow(page: $0) }
            }
            if inbox > 0 {
                QuietButton(title: inbox == 1 ? "1 note in Inbox to file" : "\(inbox) notes in Inbox to file", symbol: "tray") {
                    nav.open(.folder(store.root + "/Inbox"))
                }
                .padding(.top, 18)
            }
        }
    }
}

/// One day: its heading, the tasks due and what was written.
struct DaySection: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let day: String
    /// The day picked, which can be written in from here.
    let focus: Bool
    /// Whether it carries its own heading (not on Daily, which has one above).
    var heading = true

    var body: some View {
        let palette = look.palette
        let note = store.dailyNote(day)
        let tasks = Agenda.tasks(store.dueTasks, on: day, today: Day.today, except: note?.path)
        VStack(alignment: .leading, spacing: 0) {
            if heading { Rectangle().fill(palette.divider.opacity(0.5)).frame(height: 1).padding(.top, 26) }
            if heading { Button {
                nav.open(note.map { .note($0.path) } ?? .day(day))
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name).font(Typo.title3.weight(.semibold))
                        .foregroundStyle(palette.text)
                    Text(Day.format(day, "MMM d, yyyy")).font(Typo.subheadline).foregroundStyle(palette.secondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(Typo.footnote.weight(.semibold)).foregroundStyle(palette.secondary)
                }
                .padding(.top, 18).padding(.bottom, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain) }
            ForEach(tasks) { task in
                TaskRow(path: task.path, index: task.index, text: task.text,
                        due: task.due == day ? nil : task.due)
            }
            // While a screen is pushed over this one (the editor, say) the same note is
            // not drawn here as well: the real devices crashed laying both out at once.
            if let note, !note.body.isEmpty, !nav.coveredByPush {
                PageBody(page: note).padding(.top, tasks.isEmpty ? 2 : 14)
            }
            if focus {
                HStack(spacing: 24) {
                    QuietButton(title: note == nil ? "Write" : "Edit Note", symbol: "pencil") { write() }
                    QuietButton(title: "Add Task") { nav.sheet = .addTask }
                }
                .padding(.top, 8)
            }
        }
    }

    private var name: String {
        day == Day.today ? "Today" : Day.format(day, "EEEE")
    }

    private func write() {
        let day = day
        // Made first, then opened on the next turn, so the screen isn't
        // rebuilt while it is being pushed.
        guard let path = try? store.makeDailyNote(day) else { return nav.say("Couldn't make that note.") }
        DispatchQueue.main.async { nav.open(.note(path, edit: true)) }
    }
}

/// A day with no note yet.
struct DayScreen: View {
    @EnvironmentObject var store: NoteStore
    let day: String

    var body: some View {
        if let note = store.dailyNote(day) {
            NoteScreen(path: note.path)
        } else {
            Column {
                ScreenTitle(title: Day.shownTitle(day))
                DaySection(day: day, focus: true)
            }
        }
    }
}

/// One line that opens the capture sheet.
struct CaptureLine: View {
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav

    var body: some View {
        Button { nav.sheet = .capture } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.and.pencil")
                Text("Capture a thought…").lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "photo")
            }
            .font(Typo.body)
            .foregroundStyle(look.palette.secondary)
            .padding(.horizontal, 16).frame(minHeight: 50)
            .background(look.palette.faint, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Capture")
    }
}

/// A week across, which opens out to its month.
struct CalendarStrip: View {
    /// Always the whole month, with no way to fold it to a week.
    var monthOnly = false
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @AppStorage(Writing.weekStart) private var weekStart = 1
    @State private var folded = UserDefaults.standard.bool(forKey: "month")
    @State private var month = ""
    private var expanded: Bool { monthOnly || folded }

    var body: some View {
        let palette = look.palette
        let shown = month.isEmpty ? Day.month(nav.day) : month
        let first = Day.weekStart(nav.day, on: weekStart)
        let week: [String?] = (0..<7).map { Day.adding($0, to: first) }
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                Button {
                    withAnimation(.snappy) { month = Day.month(nav.day); folded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(Day.monthName(expanded ? shown : Day.month(nav.day))).font(Typo.subheadline.weight(.semibold))
                        if !monthOnly { Image(systemName: expanded ? "chevron.up" : "chevron.down").imageScale(.small) }
                    }
                    .foregroundStyle(palette.secondary)
                    .frame(minHeight: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(monthOnly)
                .accessibilityLabel(expanded ? "Show one week" : "Show the month")
                Spacer()
                arrow("chevron.left", "Earlier", -1, shown)
                arrow("chevron.right", "Later", 1, shown)
            }
            HStack(spacing: 0) {
                ForEach(week.compactMap { $0 }, id: \.self) { day in
                    Text(Day.format(day, "EEEEE")).font(Typo.caption.weight(.medium)).foregroundStyle(palette.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            if expanded {
                let cells = cells(of: shown)
                ForEach(0..<cells.count / 7, id: \.self) { row in
                    days(Array(cells[row * 7..<row * 7 + 7]))
                }
            } else {
                days(week)
            }
        }
        .gesture(DragGesture(minimumDistance: 30).onEnded { drag in
            guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
            step(drag.translation.width < 0 ? 1 : -1, shown)
        })
        // The numbers sit seven across, so they can only grow so far.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func arrow(_ symbol: String, _ label: String, _ by: Int, _ shown: String) -> some View {
        Button { step(by, shown) } label: {
            Image(systemName: symbol).font(Typo.subheadline.weight(.semibold))
                .foregroundStyle(look.palette.secondary)
                .frame(width: 44, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func step(_ by: Int, _ shown: String) {
        if expanded { month = Day.adding(months: by, to: shown) }
        else { nav.day = Day.adding(7 * by, to: nav.day) }
    }

    /// Whole weeks covering a month, empty outside it.
    private func cells(of month: String) -> [String?] {
        let start = Day.weekStart(month + "-01", on: weekStart)
        let weeks = (0..<6).map { w in (0..<7).map { Day.adding(w * 7 + $0, to: start) } }
        return weeks.filter { $0.contains { Day.month($0) == month } }
            .flatMap { $0.map { Day.month($0) == month ? $0 : nil } }
    }

    private func days(_ row: [String?]) -> some View {
        let palette = look.palette
        return HStack(spacing: 0) {
            ForEach(Array(row.enumerated()), id: \.offset) { _, day in
                if let day {
                    let picked = day == nav.day, today = day == Day.today
                    let marked = day <= Day.today && (store.dailyDays.contains(day) || store.dueTasks.contains { $0.due == day })
                    Button { nav.day = day } label: {
                        VStack(spacing: 2) {
                            Text(String(Int(day.suffix(2)) ?? 0))
                                .font(Typo.body.weight(picked || today ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(picked ? .white : today ? palette.accent : palette.text)
                                .frame(width: 38, height: 38)
                                .background(picked ? palette.accent : .clear, in: Circle())
                            Circle().fill(marked ? palette.secondary : .clear).frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day)
                } else {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 44)
                }
            }
        }
    }
}

/// A calendar to pick any day from; the Daily screen then shows it.
struct JumpSheet: View {
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    var body: some View {
        SheetFrame(title: "Jump to Date", confirm: "Go", ready: true, action: go) {
            Section {
                DatePicker("Day", selection: $date, displayedComponents: .date).datePickerStyle(.graphical)
            }
        }
        .onAppear { if let now = Day.date(nav.day) { date = now } }
    }

    private func go() {
        nav.show(.daily)
        nav.day = Day.string(date)
        dismiss()
    }
}
