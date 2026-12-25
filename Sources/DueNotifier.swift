import SwiftUI
import UserNotifications
#if os(macOS)
import AppKit
#endif

/// Keeps the coming mornings' notifications in step with the tasks and the
/// settings. The system delivers them whether or not Emerson is running.
final class DueNotifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = DueNotifier()

    private weak var store: NoteStore?
    private var scheduled: [DueSummary.Morning] = []
    private var scheduledMinutes = -1
    private var dayWatcher: NSObjectProtocol?
    private static let prefix = "due-summary-"

    /// Call as the app starts, so a tap on a notification is heard.
    func listen() { UNUserNotificationCenter.current().delegate = self }

    @MainActor
    func watch(_ store: NoteStore) {
        self.store = store
        store.dueWatch = { [weak self] _ in self?.update() }
        if dayWatcher == nil {
            dayWatcher = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update(again: true) }
            }
        }
        update(again: true)
    }

    /// Lays the summaries down afresh, or takes them away when turned off.
    @MainActor
    func update(again: Bool = false) {
        let defaults = UserDefaults.standard
        let on = defaults.bool(forKey: DueSummary.onKey)
        let minutes = defaults.object(forKey: DueSummary.minutesKey) as? Int ?? DueSummary.usualMinutes
        let mornings = on ? DueSummary.mornings(store?.dueTasks ?? [], now: Date(), minutes: minutes) : []
        if !again, mornings == scheduled, minutes == scheduledMinutes { return }
        scheduled = mornings
        scheduledMinutes = minutes

        let center = UNUserNotificationCenter.current()
        // Today and the days ahead that no longer have a summary. A day already
        // delivered is left in Notification Center.
        let wanted = Set(mornings.map(\.day))
        let window = DueSummary.days(now: Date(), minutes: on ? minutes : 24 * 60, calendar: .current)
        let gone = window.filter { !wanted.contains($0) }.map { Self.prefix + $0 }
        center.removePendingNotificationRequests(withIdentifiers: gone)

        for morning in mornings {
            guard let date = Day.date(morning.day) else { continue }
            var when = Calendar.current.dateComponents([.year, .month, .day], from: date)
            when.hour = minutes / 60
            when.minute = minutes % 60
            let content = UNMutableNotificationContent()
            content.title = morning.title
            content.body = morning.body
            content.sound = .default
            center.add(UNNotificationRequest(identifier: Self.prefix + morning.day, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
    }

    // MARK: Delivery

    /// Shown even with Emerson in front.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let ours = response.notification.request.identifier.hasPrefix(Self.prefix)
        DispatchQueue.main.async {
            if ours {
                #if os(macOS)
                NSApp.activate(ignoringOtherApps: true)
                if let url = URL(string: "emerson://tasks") { NSWorkspace.shared.open(url) }
                #else
                Quick.wantsTasks = true
                NotificationCenter.default.post(name: .emersonTasks, object: nil)
                #endif
            }
            done()
        }
    }
}

/// The switch and time, in Settings on every device. Kept per device.
struct DueSummarySettings: View {
    @AppStorage(DueSummary.onKey) private var on = false
    @AppStorage(DueSummary.minutesKey) private var minutes = DueSummary.usualMinutes
    @State private var refused = false

    var body: some View {
        Toggle("Morning summary of due tasks", isOn: $on)
            .onChange(of: on) {
                if on { ask() }
                DueNotifier.shared.update(again: true)
            }
            .task { await check() }
        if on {
            DatePicker("Time", selection: Binding(
                get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
                set: {
                    let p = Calendar.current.dateComponents([.hour, .minute], from: $0)
                    minutes = (p.hour ?? 8) * 60 + (p.minute ?? 0)
                    DueNotifier.shared.update(again: true)
                }), displayedComponents: .hourAndMinute)
        }
        if on, refused {
            Text("Notifications are off for Emerson. Allow them in \(Self.settingsName) > Notifications.")
                .font(.caption).foregroundStyle(.red)
        } else {
            Text("One notification with what's due and overdue. Set on each device.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    #if os(macOS)
    private static let settingsName = "System Settings"
    #else
    private static let settingsName = "Settings"
    #endif

    /// The system asks the person, the first time only.
    private func ask() {
        Task { @MainActor in
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            await check()
            DueNotifier.shared.update(again: true)
        }
    }

    @MainActor
    private func check() async {
        refused = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}
