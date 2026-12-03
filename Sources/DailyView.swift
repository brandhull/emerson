import SwiftUI

/// Daily Notes: one day after another, each with the tasks due then and its
/// note, beside a month calendar to jump around with.
struct DailyView: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette

    /// A day to bring into view.
    private struct Jump: Equatable {
        let id = UUID()
        var day: String
    }

    @State private var focus = Day.today
    @State private var pinned: Set<String> = []     // days asked for outside the usual run
    @State private var earlier = 0                  // past notes shown
    @State private var ahead = 14                   // days shown after today
    @State private var month = Day.month(Day.today)
    @State private var jump: Jump?
    @State private var showsCalendar = false

    private func days(_ today: String) -> [String] {
        var all = Set(store.dailyDays.filter { $0 < today }.sorted().suffix(earlier))
        all.formUnion((0...ahead).map { Day.adding($0, to: today) })
        all.formUnion(pinned)
        return all.sorted()
    }

    var body: some View {
        let today = Day.today
        let days = days(today)
        let hidden = store.dailyDays.contains { $0 < today && !days.contains($0) }
        GeometryReader { space in
            let wide = space.size.width >= 760
            HStack(alignment: .top, spacing: 0) {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            // The room above is part of the top, so scrolling
                            // there leaves the title where other titles are.
                            header(wide: wide).padding(.top, TitlePlace.top).id("top")
                            if hidden {
                                pill("Show Previous Days", "clock.arrow.circlepath") { earlier += 7 }
                                    .padding(.top, 12)
                            }
                            ForEach(days, id: \.self) { day in
                                DayRow(day: day, today: today, focused: day == focus, palette: palette) { focus = day; month = Day.month(day) }
                                    // Inside the id, so a day scrolled to has room above it.
                                    .padding(.top, 12)
                                    .id(day)
                            }
                            pill("Show More Days", "chevron.down") { ahead += 14 }.padding(.top, 12)
                        }
                        .frame(maxWidth: TitlePlace.column, alignment: .leading)
                        // In from the left as far as a note's title is, with
                        // or without the calendar alongside.
                        .padding(.leading, TitlePlace.leading(in: space.size.width))
                        .padding(.trailing, wide ? 28 : TitlePlace.margin)
                        .padding(.bottom, 60)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .task(id: jump?.id) {
                        guard let day = jump?.day else { return }
                        // Let a newly listed day lay itself out first.
                        try? await Task.sleep(for: .milliseconds(100))
                        guard !Task.isCancelled else { return }
                        let first = self.days(today).first == day
                        withAnimation { scroll.scrollTo(first ? "top" : day, anchor: .top) }
                    }
                }
                if wide {
                    Rectangle().fill(palette.divider.opacity(0.5)).frame(width: 0.5)
                    calendar.padding(16)
                }
            }
        }
        // Menu commands act on the day picked here.
        .onChange(of: focus, initial: true) { window.dailyFocus = focus }
        .task(id: window.dayRequest?.id) {
            guard let day = window.dayRequest?.day else { return }
            go(day)
            window.dayRequest = nil
        }
    }

    private func go(_ day: String) {
        if !days(Day.today).contains(day) { pinned.insert(day) }
        focus = day
        month = Day.month(day)
        jump = Jump(day: day)
    }

    private var calendar: some View {
        MonthCalendar(month: $month, selected: focus, marked: store.dailyDays, palette: palette) { go($0) }
    }

    private func header(wide: Bool) -> some View {
        TitleRow(title: "Daily Notes", palette: palette) {} trailing: {
            pill("Today", "arrow.uturn.backward") { go(Day.today) }
            if !wide {
                pill("Calendar", "calendar") { showsCalendar = true }
                    .popover(isPresented: $showsCalendar, arrowEdge: .bottom) {
                        MonthCalendar(month: $month, selected: focus, marked: store.dailyDays, palette: palette) {
                            showsCalendar = false
                            go($0)
                        }
                        .padding(14).background(palette.panel)
                    }
            }
        }
        .padding(.bottom, 4)
    }

    private func pill(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        PillButton(title: title, symbol: symbol, palette: palette, action: action)
    }
}

struct PillButton: View {
    let title: String
    var symbol: String? = nil
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
            }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.link)
                .padding(.horizontal, 10).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.faint))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One day: its date, the tasks due, its note and the ways to add to it.
private struct DayRow: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let day: String
    let today: String
    let focused: Bool
    let palette: Palette
    let select: () -> Void
    @State private var adding = false
    @State private var draft = ""
    @State private var showsAll = false
    @State private var showsDone = false
    @State private var hovering = false
    @FocusState private var typing: Bool

    private static let limit = 10

    var body: some View {
        let note = store.dailyNote(day)
        let tasks = Agenda.tasks(store.dueTasks, on: day, today: today, except: note?.path)
        // Today and the chosen day stand out, and offer to take more.
        let open = day == today || focused
        HStack(alignment: .top, spacing: 16) {
            Button(action: select) { dateCard }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(showsAll ? tasks : Array(tasks.prefix(Self.limit))) { row($0) }
                if tasks.count > Self.limit {
                    quiet(showsAll ? "Show Fewer Tasks" : "\(tasks.count - Self.limit) More Tasks") { showsAll.toggle() }
                }
                if let note {
                    if !tasks.isEmpty { Rectangle().fill(palette.divider.opacity(0.5)).frame(height: 0.5).padding(.vertical, 4) }
                    content(of: note)
                }
                if adding { field }
                if open {
                    HStack(spacing: 8) {
                        PillButton(title: "Add Task", symbol: "checkmark.square", palette: palette) {
                            adding = true
                            DispatchQueue.main.async { typing = true }
                        }
                        if note == nil {
                            PillButton(title: "Create Daily Note", symbol: "doc.badge.plus", palette: palette) {
                                window.make("Create Daily Note") { try $0.createDailyNote(day) }
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(open ? palette.border : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var dateCard: some View {
        let isToday = day == today
        let near = Day.label(day, today: today)
        return VStack(alignment: .leading, spacing: 2) {
            Text(Day.format(day, day.prefix(4) == today.prefix(4) ? "MMM d" : "MMM d, yyyy"))
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.text)
            if ["Today", "Tomorrow", "Yesterday"].contains(near) {
                Text(near).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isToday ? palette.link : palette.secondary)
            }
            Text(Day.format(day, "EEEE")).font(.system(size: 12)).foregroundStyle(palette.secondary)
        }
        .padding(12)
        .frame(width: 108, alignment: .topLeading)
        .frame(minHeight: 72, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(isToday ? palette.accent.opacity(0.13) : palette.faint))
        .contentShape(Rectangle())
    }

    private func row(_ task: DueTask) -> some View {
        let page = store.pages[task.path]
        return BlockView(block: .task(level: 0, done: false, text: task.text), number: nil, palette: palette,
                         base: page.map(PageContent.base) ?? URL(fileURLWithPath: store.root),
                         due: task.due, dayShown: day, source: page?.title,
                         openSource: { window.openFromClick(task.path) },
                         setDue: { window.setDue(task.path, index: task.index, to: $0) },
                         schedule: { window.showCalendar(task.path, title: $0) }) {
            window.toggleTask(task.path, index: task.index)
        }
    }

    /// The day's note as it reads on its page, with finished tasks tucked away.
    @ViewBuilder private func content(of note: Page) -> some View {
        let items = Item.list(for: note)
        let done = items.lastIndex(where: \.isCompletedHeading) ?? items.count
        HStack(spacing: 12) {
            Button { window.openFromClick(note.path) } label: {
                HStack(spacing: 4) {
                    Text("Daily Note")
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.link)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { PageMenu(path: note.path) }
            // Out of the way until the day is chosen or pointed at.
            quiet("Edit") { window.edit(note.path) }
                .opacity(day == today || focused || hovering ? 1 : 0.001)
            quiet("Change Date") { window.showChangeDate(note.path) }
                .opacity(day == today || focused || hovering ? 1 : 0.001)
        }
        if items.isEmpty {
            Text("Nothing in this note yet.").font(.system(size: palette.size - 1)).foregroundStyle(palette.secondary)
        }
        blocks(items, 0..<done, of: note)
        if done < items.count {
            HStack(spacing: 14) {
                quiet(showsDone ? "Hide Completed Tasks" : "View Completed Tasks") { showsDone.toggle() }
                if showsDone { FinishedButton(page: note, palette: palette) }
            }
            if showsDone { blocks(items, (done + 1)..<items.count, of: note) }
        }
    }

    private func blocks(_ items: [Item], _ range: Range<Int>, of note: Page) -> some View {
        ForEach(range, id: \.self) { i in
            Group {
                switch items[i] {
                case .block(let block, let number, let task):
                    BlockView(block: block, number: number, palette: palette, base: PageContent.base(note),
                              dayShown: day, setDue: task.map { index in { window.setDue(note.path, index: index, to: $0) } },
                              schedule: { window.showCalendar(note.path, title: $0) }) {
                        if let task { window.toggleTask(note.path, index: task) }
                    }
                    .fontDesign(note.shownFont.design)
                case .subPage(let path, let title):
                    Button { window.openFromClick(path) } label: { PageRow(path: path, title: title, palette: palette) }
                        .buttonStyle(.plain)
                        .contextMenu { PageMenu(path: path) }
                case .video(let video, let title):
                    VideoBlock(video: video, title: title, palette: palette)
                case .file(let file):
                    FileRow(file: file, page: note.path, palette: palette)
                case .picture(let picture):
                    PictureView(picture: picture, page: note.path, palette: palette)
                }
            }
            // The row above already spaces the first one.
            .padding(.top, i == range.lowerBound ? 0 : max(items[i].gap(after: items[i - 1]) - 6, 0))
        }
    }

    private var field: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(palette.text.opacity(0.3))
                .frame(width: 14, height: 14)
            TextField("New task, then Return", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: palette.size))
                .foregroundStyle(palette.text)
                .focused($typing)
                .onSubmit { add() }
                .onKeyPress(.escape) { close(); return .handled }
            Button { close() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondary) }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel new task")
        }
        .padding(.vertical, 4)
    }

    /// Return adds the task and stays ready for another; empty, it closes.
    private func add() {
        guard !draft.trimmingCharacters(in: .whitespaces).isEmpty else { return close() }
        let words = draft
        window.make("Add Task") { try $0.addTask(words, on: day) }
        draft = ""
        DispatchQueue.main.async { typing = true }
    }

    private func close() {
        adding = false
        draft = ""
    }

    private func quiet(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondary)
                .padding(.vertical, 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A month, Sunday first. Today is filled, and a dot marks a day with a note.
struct MonthCalendar: View {
    @Binding var month: String
    let selected: String?
    var marked: Set<String> = []
    var unavailable: Set<String> = []   // days that can't be picked
    let palette: Palette
    let pick: (String) -> Void

    var body: some View {
        let today = Day.today
        let cells = Day.grid(month)
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text(Day.format(month + "-01", "MMMM yyyy"))
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text)
                Spacer()
                arrow("chevron.left", "Previous month", -1)
                arrow("chevron.right", "Next month", 1)
            }
            .padding(.leading, 6)
            HStack(spacing: 0) {
                ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, name in
                    Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.secondary)
                        .frame(width: 30)
                }
            }
            VStack(spacing: 2) {
                ForEach(0..<6, id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { weekday in
                            if let day = cells.indices.contains(week * 7 + weekday) ? cells[week * 7 + weekday] : nil {
                                cell(day, today: today)
                            } else {
                                Color.clear.frame(width: 30, height: 34)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 210)
    }

    private func arrow(_ symbol: String, _ label: String, _ by: Int) -> some View {
        Button { month = Day.adding(months: by, to: month) } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.secondary)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func cell(_ day: String, today: String) -> some View {
        let isToday = day == today
        let hasNote = marked.contains(day)
        return Button { pick(day) } label: {
            VStack(spacing: 2) {
                Text(String(Int(day.suffix(2)) ?? 0))
                    .font(.system(size: 12, weight: isToday || hasNote ? .semibold : .regular))
                    .foregroundStyle(isToday ? Color.white : palette.text.opacity(hasNote ? 1 : 0.75))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(isToday ? palette.accent : day == selected ? palette.accent.opacity(0.22) : .clear))
                Circle().fill(hasNote ? palette.accent : .clear).frame(width: 4, height: 4)
            }
            .frame(width: 30, height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(unavailable.contains(day))
        .accessibilityLabel(Day.format(day, "MMMM d") + (hasNote ? ", has a note" : ""))
    }
}

/// Picks a new day for a daily note. Days that have one are dimmed.
struct ChangeDatePanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let path: String
    @State private var month: String

    init(palette: Palette, path: String) {
        self.palette = palette
        self.path = path
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        _month = State(initialValue: Day.month(name))
    }

    var body: some View {
        let day = store.dailyDay(of: path) ?? Day.today
        let today = Day.today
        let taken = store.dailyDays.subtracting([day])
        PanelCard(palette: palette, width: 320) {
            HStack {
                Text("Move the \(Day.format(day, "MMM d")) note to").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.text)
                Spacer()
                Button { window.panel = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(palette.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Cancel date change")
            }
            .padding(.horizontal, 18).frame(height: 50)
            Rectangle().fill(palette.border).frame(height: 0.5)
            VStack(spacing: 12) {
                HStack(spacing: 6) {
                    ForEach([("Today", today), ("Tomorrow", Day.adding(1, to: today))], id: \.1) { title, choice in
                        PillButton(title: title, symbol: "calendar", palette: palette) { pick(choice) }
                            .labelStyle(.titleOnly)
                            .disabled(taken.contains(choice) || choice == day)
                            .opacity(taken.contains(choice) || choice == day ? 0.4 : 1)
                    }
                }
                MonthCalendar(month: $month, selected: day, marked: taken, unavailable: taken, palette: palette) { pick($0) }
                Text("Days with a dot already have a note.").font(.system(size: 11)).foregroundStyle(palette.secondary)
            }
            .padding(14)
        }
    }

    private func pick(_ day: String) {
        window.panel = nil
        window.changeDate(path, to: day)
    }
}

/// The ways to say when a task is due.
struct DuePicker: View {
    let day: String?
    let palette: Palette
    let set: (String?) -> Void
    @State private var month: String

    init(day: String?, palette: Palette, set: @escaping (String?) -> Void) {
        self.day = day
        self.palette = palette
        self.set = set
        _month = State(initialValue: Day.month(day ?? Day.today))
    }

    var body: some View {
        let today = Day.today
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                choice("Today", today)
                choice("Tomorrow", Day.adding(1, to: today))
                choice("Next Week", Day.nextMonday(after: today))
            }
            MonthCalendar(month: $month, selected: day, palette: palette) { set($0) }
            if day != nil {
                Button("Remove Due Date") { set(nil) }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondary)
            }
        }
        .padding(14)
        .background(palette.panel)
    }

    private func choice(_ title: String, _ value: String) -> some View {
        PillButton(title: title, symbol: "calendar", palette: palette) { set(value) }
            .labelStyle(.titleOnly)
    }
}
