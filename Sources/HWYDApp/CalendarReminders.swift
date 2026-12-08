import Foundation
import HWYDCore

/// Meeting reminders as floating alerts, each shown once: « Rejoindre et enregistrer » and
/// « Enregistrer sans rejoindre » for an online meeting, « Enregistrer la réunion » for a room;
/// a click shows HWYD. A meeting cancelled or over takes its reminder away.
@MainActor final class CalendarReminders {
    static let prefix = "calendar.reminder."
    static let testID = "calendar.reminder-test"
    private let alerts: FloatingAlertCenter
    private let activate: @MainActor (_ id: String, _ join: Bool) -> Void
    private let open: @MainActor () -> Void
    private var shown: Set<String> = []

    init(alerts: FloatingAlertCenter, activate: @escaping @MainActor (String, Bool) -> Void, open: @escaping @MainActor () -> Void) {
        self.alerts = alerts; self.activate = activate; self.open = open
    }
    /// Shows the reminders due at `now` among `events`, `minutes` before each start, and returns
    /// the time of the next one.
    func update(_ events: [CalendarContext], minutes: Int, now: Date) -> Date? {
        let ids = Set(events.map(\.id))
        shown.formIntersection(ids)
        for alert in alerts.alerts where alert.id.hasPrefix(Self.prefix) && !ids.contains(String(alert.id.dropFirst(Self.prefix.count))) {
            alerts.withdraw(alert.id)
        }
        let reminders = MeetingRules.reminders(events, minutes: minutes, now: now)
        for event in reminders.due where shown.insert(event.id).inserted {
            alerts.show(alert(event))
        }
        return reminders.next
    }
    func showTest() {
        alerts.show(FloatingAlert(id: Self.testID, symbol: "calendar", title: String(localized: "HWYD · Rappel de test"),
                                  message: String(localized: "Les rappels sont prêts. Ce test ne démarre aucun enregistrement."),
                                  actions: [], opened: "open", closed: "close") { [weak self] in if $0 == "open" { self?.open() } })
    }
    func clear() {
        shown = []
        for alert in alerts.alerts where alert.id.hasPrefix(Self.prefix) || alert.id == Self.testID { alerts.withdraw(alert.id) }
    }
    private func alert(_ event: CalendarContext) -> FloatingAlert {
        let actions = event.meetingURL == nil
            ? [FloatingAlert.Action(id: "record", title: String(localized: "Enregistrer la réunion"), primary: true)]
            : [FloatingAlert.Action(id: "join-record", title: String(localized: "Rejoindre et enregistrer"), primary: true),
               FloatingAlert.Action(id: "record", title: String(localized: "Enregistrer sans rejoindre"))]
        return FloatingAlert(id: Self.prefix + event.id, symbol: "calendar", title: String(localized: "Une réunion va commencer"),
                             message: String(localized: "« \(event.title) » à \(event.start.formatted(date: .omitted, time: .shortened))."),
                             actions: actions, opened: "open", closed: "close") { [weak self] action in
            switch action {
            case "join-record", "record": self?.activate(event.id, action == "join-record")
            case "open": self?.open()
            default: break
            }
        }
    }
}
