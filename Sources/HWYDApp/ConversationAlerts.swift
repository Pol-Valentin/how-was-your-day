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
    private let notifications: SystemNotifications
    private var shown: ConversationProposal?
    /// The meetings under way when the shown proposal was posted, offered in its menu.
    private var meetings: [CalendarContext] = []
    private var changes: AnyCancellable?
    private weak var detector: ConversationDetector?
    private var underWay: @MainActor () -> [CalendarContext] = { [] }
    private var record: @MainActor (CalendarContext?, Bool) -> Void = { _, _ in }
    private var choose: @MainActor ([CalendarContext]) -> Void = { _ in }
    private var ignore: @MainActor (ConversationApp) -> Void = { _ in }

    init(notifications: SystemNotifications) { self.notifications = notifications }

    /// Follows the proposals of `detector`. `meetings` gives the calendar's meetings under way;
    /// `record` starts the capture the user accepted, of one of them or of none, and reveals it when
    /// the answer brought HWYD forward; `choose` asks in HWYD which meeting to record; `ignore` never
    /// proposes the application again.
    func follow(_ detector: ConversationDetector, meetings: @escaping @MainActor () -> [CalendarContext],
                record: @escaping @MainActor (CalendarContext?, _ reveal: Bool) -> Void,
                choose: @escaping @MainActor ([CalendarContext]) -> Void,
                ignore: @escaping @MainActor (ConversationApp) -> Void) {
        self.detector = detector; underWay = meetings
        self.record = record; self.choose = choose; self.ignore = ignore
        register()
        changes = detector.$proposal.sink { [weak self] proposal in
            MainActor.assumeIsolated { self?.show(proposal) }
        }
    }
    /// Answers the notification of the proposal `userInfo` names; only the proposal still pending
    /// is answered, and an older notification goes away.
    func answer(_ action: String, userInfo: [AnyHashable: Any]) {
        guard let detector else { return }
        guard let pending = detector.proposal, pending.id.uuidString == userInfo["proposal"] as? String else {
            if detector.proposal == nil { notifications.withdraw([Self.proposalID]) }
            return
        }
        switch ConversationAnswer(action: action, shown: meetings, underWay: action == ConversationAnswer.click ? underWay() : []) {
        case .record(let meeting, let reveal): detector.answer(); record(meeting, reveal)
        case .choose(let meetings): detector.answer(); choose(meetings)
        case .decline: detector.answer()
        case .ignore: ignore(pending.app)
        case .none: break
        }
    }
    /// A proposal left by an earlier launch answers nothing: it goes away once this instance
    /// answers notifications.
    func withdrawEarlierProposal() {
        notifications.withdraw([Self.proposalID])
    }
    /// Its actions name the meetings under way: it is registered again before each proposal.
    private func register() {
        notifications.register([category()]) { [weak self] in self?.answer($0, userInfo: $1) }
    }
    private func category() -> UNNotificationCategory {
        let record = meetings.isEmpty
            ? [UNNotificationAction(identifier: ConversationAnswer.recordWithoutMeeting, title: String(localized: "conversation.record", defaultValue: "Enregistrer", comment: "Records the conversation another app holds"), options: [])]
            : ConversationAnswer.offered(meetings).map { meeting in
                UNNotificationAction(identifier: ConversationAnswer.recordAction(meeting), title: String(localized: "Enregistrer « \(meeting.title) »"), options: [])
            } + [UNNotificationAction(identifier: ConversationAnswer.recordWithoutMeeting, title: String(localized: "Enregistrer sans événement"), options: [])]
        return UNNotificationCategory(identifier: Self.category, actions: record + [
            UNNotificationAction(identifier: ConversationAnswer.declineAction, title: String(localized: "Pas cette fois"), options: []),
            UNNotificationAction(identifier: ConversationAnswer.ignoreAction, title: String(localized: "Ignorer cette app"), options: [])
        ], intentIdentifiers: [], options: [.customDismissAction])
    }
    private func show(_ proposal: ConversationProposal?) {
        guard proposal != shown else { return }
        shown = proposal
        guard let proposal else { meetings = []; notifications.withdraw([Self.proposalID]); return }
        meetings = underWay()
        register()
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Une conversation semble en cours")
        content.body = meetings.isEmpty
            ? String(localized: "\(proposal.app.name) utilise le micro. Cliquez pour l’enregistrer avec HWYD.")
            : String(localized: "\(proposal.app.name) utilise le micro. Cliquez pour choisir la réunion à enregistrer.")
        content.categoryIdentifier = Self.category
        content.userInfo = ["proposal": proposal.id.uuidString]
        notifications.post(Self.proposalID, content)
    }
}
