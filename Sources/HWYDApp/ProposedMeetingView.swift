import SwiftUI
import HWYDCore

/// Asks which meeting of the calendar a clicked recording proposal records, or none.
struct ProposedMeetingView: View {
    @EnvironmentObject var model: AppModel
    let meetings: [CalendarContext]
    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                card.frame(maxWidth: 720).padding(.horizontal, 48).padding(.vertical, 56)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }
    private var card: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 22) {
                Eyebrow(text: String(localized: "Une conversation semble en cours"))
                Text("Quelle réunion enregistrer ?").font(.system(size: Studio.Size.title, weight: .semibold)).tracking(-0.7)
                VStack(spacing: 0) {
                    ForEach(meetings) { meeting in
                        row(meeting)
                        if meeting.id != meetings.last?.id { Rectangle().fill(Studio.line).frame(height: 1) }
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Studio.line))
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 36).padding(.top, 32).padding(.bottom, 30)
            HStack(spacing: 18) {
                Button("Annuler") { model.library() }.buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
                Spacer(minLength: 8)
                Button("Enregistrer sans événement") { model.recordProposedConversation(reveal: true) }
                    .buttonStyle(StudioButtonStyle()).disabled(model.isStarting)
            }
            .padding(.horizontal, 24).padding(.vertical, 15).background(Studio.inset)
            .overlay(alignment: .top) { Rectangle().fill(Studio.line).frame(height: 1) }
        }
        .background(Studio.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Studio.line))
    }
    private func row(_ meeting: CalendarContext) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "calendar").foregroundStyle(Studio.muted)
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title).font(.system(size: Studio.Size.body, weight: .semibold)).lineLimit(1)
                Text(verbatim: "\(meeting.start.formatted(date: .omitted, time: .shortened)) – \(meeting.end.formatted(date: .omitted, time: .shortened)) · \(meeting.calendarTitle)")
                    .font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted).lineLimit(1)
            }
            Spacer(minLength: 12)
            Button { model.recordProposedConversation(meeting: meeting, reveal: true) } label: { Label(String(localized: "conversation.record", defaultValue: "Enregistrer", comment: "Records the conversation another app holds"), systemImage: "record.circle") }
                .buttonStyle(StudioButtonStyle(primary: true, destructive: true)).disabled(model.isStarting)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}
