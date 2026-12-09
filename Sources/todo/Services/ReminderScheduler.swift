import Foundation
@preconcurrency import UserNotifications

/// Keeps the system's pending notifications equal to what the list says.
///
/// Rebuilt from scratch on every change rather than patched: a delete, an undo
/// or a tick then needs no code of its own, and nothing can be left behind.
@MainActor
final class ReminderScheduler {
    struct Planned: Equatable {
        let id: UUID
        let title: String
        let date: Date
    }

    /// What should be pending. macOS keeps at most 64, so the soonest win.
    nonisolated static func planned(
        _ items: [TodoItem], now: Date = Date(), calendar: Calendar = .current
    ) -> [Planned] {
        items
            .compactMap { item -> Planned? in
                guard !item.done, let date = item.reminder?.fireDate(calendar: calendar),
                      date > now else { return nil }
                return Planned(id: item.id, title: item.title, date: date)
            }
            .sorted { $0.date < $1.date }
            .prefix(64)
            .map { $0 }
    }

    nonisolated static let category = "reminder"
    static let done = "done"
    static let snooze = "snooze"

    /// Told when the user has turned notifications off, so the panel can say so.
    var onWarning: ((String?) -> Void)?

    /// The centre traps outside an app bundle, which is how the self-test and
    /// `swift build` binaries run.
    static var isAvailable: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func register(delegate: UNUserNotificationCenterDelegate) {
        guard Self.isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        center.getNotificationSettings { settings in
            // 0 no pop-up, 1 banner (goes away), 2 alert (stays).
            Diag.log("notification settings: status=\(settings.authorizationStatus.rawValue) "
                + "alertStyle=\(settings.alertStyle.rawValue)")
        }
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.category,
            actions: [
                UNNotificationAction(identifier: Self.done, title: "Done"),
                UNNotificationAction(identifier: Self.snooze, title: "Snooze 1 hour"),
            ],
            intentIdentifiers: []
        )])
    }

    func sync(_ items: [TodoItem]) {
        guard Self.isAvailable else { return }
        let center = UNUserNotificationCenter.current()

        // Banners already on screen for finished or deleted tasks go too.
        let live = Set(items.filter { !$0.done }.map(\.id.uuidString))
        center.getDeliveredNotifications { delivered in
            center.removeDeliveredNotifications(withIdentifiers:
                delivered.map(\.request.identifier).filter { !live.contains($0) })
        }

        let planned = Self.planned(items)
        center.removeAllPendingNotificationRequests()
        guard !planned.isEmpty else {
            onWarning?(nil)
            return
        }

        // Asked only once there is something to remind about.
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            // Allowed is not the same as popping up: with no alert style the
            // notification goes straight to Notification Center, silently.
            center.getNotificationSettings { [weak self] settings in
                let quiet = settings.alertStyle == .none
                Diag.log("notifications: granted=\(granted) "
                    + "alertStyle=\(settings.alertStyle.rawValue) "
                    + "alerts=\(settings.alertSetting.rawValue)")
                Task { @MainActor in
                    self?.onWarning?(!granted
                        ? "reminders are off. allow todo under System Settings ▸ Notifications."
                        : quiet ? "reminders will not pop up. choose Banners for todo under "
                            + "System Settings ▸ Notifications."
                        : nil)
                }
            }
            guard granted else { return }
            for entry in planned {
                let content = UNMutableNotificationContent()
                content.title = entry.title
                content.sound = .default
                content.categoryIdentifier = Self.category
                let when = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute, .second], from: entry.date)
                center.add(UNNotificationRequest(
                    identifier: entry.id.uuidString,
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
                )) { error in
                    if let error { Diag.log("reminder not scheduled: \(error)") }
                }
            }
        }
    }

}
