import Combine
import Foundation
@preconcurrency import UserNotifications
import HWYDCore

/// The proposal to record a conversation another application seems to hold, as a system
/// notification: the user is in that application, not in HWYD. It carries « Enregistrer »,
/// « Pas cette fois » and « Ignorer cette app »; while calendar meetings are under way, its menu
/// records one of them or « sans événement », and a click asks in HWYD which one. Without a meeting,
/// clicking it records and shows the capture, since the system brings HWYD forward then.
/// Dismissing it declines, and not answering leaves it until the conversation is over. Nothing is
/// recorded without one of these answers.
@MainActor final class ConversationAlerts {
    static let proposalID = "hwyd.conversation.proposal"
    private static let category = "conversation-proposal"
    private static let meetingCategory = "conversation-proposal-meetings"
    private let notifications: SystemNotifications
    private var shown: ConversationProposal?
    /// The meetings under way when the shown proposal was posted, in its menu's order.
    private var meetings: [CalendarContext] = []
    private var changes: AnyCancellable?
    private var handler: SystemNotifications.Handler?

    init(notifications: SystemNotifications) { self.notifications = notifications }

    /// Follows the proposals of `detector`. `meetings` gives the calendar's meetings under way;
    /// `record` starts the capture the user accepted, of one of them or of none, and reveals it when
    /// the answer brought HWYD forward; `choose` asks in HWYD which meeting to record; `ignore` never
    /// proposes the application again.
    func follow(_ detector: ConversationDetector, meetings: @escaping @MainActor () -> [CalendarContext],
                record: @escaping @MainActor (CalendarContext?, _ reveal: Bool) -> Void,
                choose: @escaping @MainActor ([CalendarContext]) -> Void,
                ignore: @escaping @MainActor (ConversationApp) -> Void) {
        guard notifications.allowed else { return }
        let handler: SystemNotifications.Handler = { [weak self, weak detector] action, userInfo in
            guard let self, let detector else { return }
            // Only the proposal still pending: an older notification answers nothing and goes away.
            guard let pending = detector.proposal, pending.id.uuidString == userInfo["proposal"] as? String else {
                if detector.proposal == nil { notifications.withdraw([Self.proposalID]) }
                return
            }
            switch ConversationAnswer(action: action, meetings: self.meetings) {
            case .record(let meeting, let reveal): detector.answer(); record(meeting, reveal)
            case .choose(let meetings): detector.answer(); choose(meetings)
            case .decline: detector.answer()
            case .ignore: ignore(pending.app)
            case .none: break
            }
        }
        self.handler = handler
        notifications.register([category(Self.category, meetings: [])], handler: handler)
        changes = detector.$proposal.sink { [weak self] proposal in
            MainActor.assumeIsolated { self?.show(proposal, meetings: proposal == nil ? [] : meetings()) }
        }
    }
    /// A proposal left by an earlier launch answers nothing: it goes away once this instance
    /// answers notifications.
    func withdrawEarlierProposal() {
        notifications.withdraw([Self.proposalID])
    }
    private func category(_ identifier: String, meetings: [CalendarContext]) -> UNNotificationCategory {
        let record = meetings.isEmpty
            ? [UNNotificationAction(identifier: "record", title: String(localized: "conversation.record", defaultValue: "Enregistrer", comment: "Records the conversation another app holds"), options: [])]
            : ConversationAnswer.offered(meetings).enumerated().map { index, meeting in
                UNNotificationAction(identifier: ConversationAnswer.recordAction(index), title: String(localized: "Enregistrer « \(meeting.title) »"), options: [])
            } + [UNNotificationAction(identifier: "record", title: String(localized: "Enregistrer sans événement"), options: [])]
        return UNNotificationCategory(identifier: identifier, actions: record + [
            UNNotificationAction(identifier: "decline", title: String(localized: "Pas cette fois"), options: []),
            UNNotificationAction(identifier: "ignore", title: String(localized: "Ignorer cette app"), options: [])
        ], intentIdentifiers: [], options: [.customDismissAction])
    }
    private func show(_ proposal: ConversationProposal?, meetings: [CalendarContext]) {
        guard proposal != shown else { return }
        shown = proposal
        self.meetings = meetings
        guard let proposal else { notifications.withdraw([Self.proposalID]); return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Une conversation semble en cours")
        if meetings.isEmpty {
            content.body = String(localized: "\(proposal.app.name) utilise le micro. Cliquez pour l’enregistrer avec HWYD.")
            content.categoryIdentifier = Self.category
        } else {
            content.body = String(localized: "\(proposal.app.name) utilise le micro. Cliquez pour choisir la réunion à enregistrer.")
            content.categoryIdentifier = Self.meetingCategory
            if let handler { notifications.register([category(Self.meetingCategory, meetings: meetings)], handler: handler) }
        }
        content.userInfo = ["proposal": proposal.id.uuidString]
        notifications.post(Self.proposalID, content)
    }
}
