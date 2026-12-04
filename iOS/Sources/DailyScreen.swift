import SwiftUI

/// Where the app opens: a week to pick a day from, a line to capture into, the
/// day's tasks and note, then the days coming up.
struct DailyScreen: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    /// How many earlier weeks (with notes) are showing; one more each time.
    @State private var earlier = 0
    @AppStorage(Writing.weekStart) private var weekStart = 1

    var body: some View {
        let day = nav.day
        Column {
            ScreenTitle(title: "Daily", gear: true) {
                if day != Day.today { QuietButton(title: "Today", symbol: "arrow.uturn.backward") { nav.day = Day.today } }
            }
            CalendarStrip()
            DaySection(day: day, focus: true)
            let weeks = pastWeeks(before: day)
            ForEach(Array(weeks.prefix(earlier)), id: \.start) { week in
                GroupLabel(words: "Week of " + Day.format(week.start, "MMM d")).padding(.top, 26)
                ForEach(week.days, id: \.self) { DaySection(day: $0, focus: false) }
            }
            let earlierButtons = Group {
                if earlier < weeks.count {
                    QuietButton(title: earlier == 0 ? "Show Earlier Days" : "Show Another Week",
                                symbol: "clock.arrow.circlepath") { earlier += 1 }
                }
                if earlier > 0 {
                    QuietButton(title: "Hide", symbol: "eye.slash") { earlier = 0 }
                }
                QuietButton(title: "Jump to Date…", symbol: "calendar") { nav.sheet = .jump }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { earlierButtons }
                VStack(alignment: .leading, spacing: 0) { earlierButtons }
            }
            .lineLimit(1)
            .padding(.top, 20)
        }
    }

    /// Earlier days with a note, gathered by week, the latest week first.
    /// Weeks with no note are skipped.
    private func pastWeeks(before day: String) -> [(start: String, days: [String])] {
        let days = store.dailyDays.filter { $0 < day }.sorted(by: >)
        var weeks: [(start: String, days: [String])] = []
        for d in days {
            let start = Day.weekStart(d, on: weekStart)
            if weeks.last?.start == start { weeks[weeks.count - 1].days.append(d) }
            else { weeks.append((start, [d])) }
        }
        return weeks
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

    var body: some View {
        let palette = look.palette
        let note = store.dailyNote(day)
        let tasks = Agenda.tasks(store.dueTasks, on: day, today: Day.today, except: note?.path)
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(palette.divider.opacity(0.5)).frame(height: 1).padding(.top, 26)
            Button {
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
            .buttonStyle(.plain)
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
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @AppStorage(Writing.weekStart) private var weekStart = 1
    @State private var expanded = UserDefaults.standard.bool(forKey: "month")
    @State private var month = ""

    var body: some View {
        let palette = look.palette
        let shown = month.isEmpty ? Day.month(nav.day) : month
        let first = Day.weekStart(nav.day, on: weekStart)
        let week: [String?] = (0..<7).map { Day.adding($0, to: first) }
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                Button {
                    withAnimation(.snappy) { month = Day.month(nav.day); expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(Day.monthName(expanded ? shown : Day.month(nav.day))).font(Typo.subheadline.weight(.semibold))
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").imageScale(.small)
                    }
                    .foregroundStyle(palette.secondary)
                    .frame(minHeight: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
