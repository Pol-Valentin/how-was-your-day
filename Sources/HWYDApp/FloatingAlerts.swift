import AppKit
import Combine
import HWYDCore
import SwiftUI

/// An alert shown over every app in a floating panel, its answers in sight: the user is in a call,
/// not in HWYD. `answer` receives the identifier of the action chosen, `opened` for a click on the
/// card and `closed` for its close button; an alert that expires or is withdrawn answers nothing.
struct FloatingAlert: Identifiable {
    struct Action: Identifiable, Equatable {
        let id: String
        let title: String
        /// Main answers stack in full width; the others share a row.
        var primary = false
    }
    static let opened = "open"
    static let closed = "close"
    let id: String
    let title: String
    let message: String
    let actions: [Action]
    let answer: @MainActor (String) -> Void
}

/// The floating alerts on screen and their timers: one per identifier, the newest replacing the
/// one it names. Each leaves after the lifetime chosen in the settings unless kept until answered.
@MainActor final class FloatingAlertCenter: ObservableObject {
    @Published private(set) var alerts: [FloatingAlert] = []
    /// Applies to the alerts shown from now on.
    var lifetime: FloatingAlertLifetime
    private var timers: [String: Task<Void, Never>] = [:]
    private let wait: (Duration) -> @Sendable () async throws -> Void

    convenience init(lifetime: FloatingAlertLifetime) { self.init(clock: ContinuousClock(), lifetime: lifetime) }
    /// Times the alerts on `clock`; a check passes a clock it advances itself.
    init<C: Clock<Duration>>(clock: C, lifetime: FloatingAlertLifetime) {
        self.lifetime = lifetime
        wait = { delay in
            let deadline = clock.now.advanced(by: delay)
            return { try await clock.sleep(until: deadline, tolerance: nil) }
        }
    }
    func show(_ alert: FloatingAlert) {
        withdraw(alert.id)
        alerts.append(alert)
        guard let duration = lifetime.duration else { return }
        let wait = wait(duration)
        timers[alert.id] = Task { [weak self] in
            try? await wait()
            guard !Task.isCancelled else { return }
            self?.withdraw(alert.id)
        }
    }
    func withdraw(_ id: String) {
        timers.removeValue(forKey: id)?.cancel()
        alerts.removeAll { $0.id == id }
    }
    /// Takes the alert away, then hands it the answer.
    func answer(_ id: String, _ action: String) {
        guard let alert = alerts.first(where: { $0.id == id }) else { return }
        withdraw(id)
        alert.answer(action)
    }
}

/// The panel holding the floating alerts, at the top right of the screen, over every space and
/// full-screen app. It never takes the focus from the call and stays out of screen sharing.
@MainActor final class FloatingAlertPanel {
    private let center: FloatingAlertCenter
    private var panel: NSPanel?
    private var changes: Set<AnyCancellable> = []
    init(center: FloatingAlertCenter) {
        self.center = center
        center.$alerts.receive(on: DispatchQueue.main).sink { [weak self] alerts in
            MainActor.assumeIsolated { alerts.isEmpty ? self?.panel?.orderOut(nil) : self?.show() }
        }.store(in: &changes)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }.store(in: &changes)
    }
    private func show() {
        if panel == nil {
            let host = FirstClickHostingView(rootView: FloatingAlertStack(center: center))
            host.sizingOptions = []
            host.onResize = { [weak self] in self?.place() }
            let panel = OverlayPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isFloatingPanel = true; panel.level = .floating; panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.isReleasedWhenClosed = false; panel.isMovable = false
            panel.sharingType = .none
            panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = false
            panel.contentView = host
            self.panel = panel
        }
        place()
        panel?.orderFrontRegardless()
    }
    private func place() {
        guard let panel, let size = panel.contentView?.fittingSize, let screen = NSScreen.main?.visibleFrame else { return }
        panel.setFrame(NSRect(x: screen.maxX - size.width, y: screen.maxY - size.height, width: size.width, height: size.height), display: true)
    }
}

struct FloatingAlertStack: View {
    @ObservedObject var center: FloatingAlertCenter
    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ForEach(center.alerts) { alert in
                FloatingAlertCard(alert: alert) { center.answer(alert.id, $0) }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(20)
        .animation(.spring(duration: 0.3), value: center.alerts.map(\.id))
    }
}

struct FloatingAlertCard: View {
    let alert: FloatingAlert
    let answer: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "waveform").font(.system(size: Studio.Size.heading, weight: .semibold)).foregroundStyle(Studio.mint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(alert.title).font(.system(size: Studio.Size.body, weight: .semibold))
                    Text(alert.message).font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { answer(FloatingAlert.closed) } label: {
                    Image(systemName: "xmark").font(.system(size: Studio.Size.caption, weight: .semibold)).frame(width: 18, height: 18).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Studio.muted).accessibilityLabel("Fermer")
            }
            let main = alert.actions.filter(\.primary), others = alert.actions.filter { !$0.primary }
            ForEach(main) { action in
                Button { answer(action.id) } label: { Text(verbatim: action.title).lineLimit(1).frame(maxWidth: .infinity) }
                    .buttonStyle(StudioButtonStyle(primary: true, compact: true))
            }
            if !others.isEmpty {
                HStack(spacing: 8) {
                    ForEach(others) { action in
                        Button { answer(action.id) } label: { Text(verbatim: action.title).lineLimit(1).fixedSize() }
                            .buttonStyle(StudioButtonStyle(compact: true))
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(14).frame(width: 380, alignment: .leading)
        .background(Studio.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Studio.line))
        .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
        .foregroundStyle(Studio.text)
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { answer(FloatingAlert.opened) }
        .accessibilityElement(children: .contain)
    }
}

extension FloatingAlertLifetime {
    var title: String {
        switch seconds {
        case 0: String(localized: "Jusqu’à ma réponse")
        case 30: String(localized: "30 secondes")
        case 60: String(localized: "1 minute")
        default: String(localized: "\(seconds / 60) minutes")
        }
    }
}
