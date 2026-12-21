import SwiftUI

struct PlayerServerNotice: Identifiable {
    let id = UUID()
    let title: String
    let message: String?
    let warning: Bool

    init(reason: String?) {
        title = PlaybackNotice.endedByAdministrator.message
        message = Self.text(reason)
        warning = true
    }

    init?(frame: PlaybackControl.Frame) {
        let fallback: String
        switch frame.name {
        case "display_message":
            guard Self.text(frame.payload?.message) != nil else { return nil }
            fallback = L10n.string("Message from the server")
        case "server_restarting":
            fallback = L10n.string("The server is restarting.")
        case "server_shutting_down":
            fallback = L10n.string("The server is shutting down.")
        default:
            return nil
        }
        title = Self.text(frame.payload?.title) ?? fallback
        message = Self.text(frame.payload?.message)
        warning = frame.name != "display_message"
    }

    private static func text(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

struct PlayerServerBanner: View {
    let notice: PlayerServerNotice
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: notice.warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(notice.warning ? Color.orange : Color.accentColor)
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                content.fixedSize(horizontal: false, vertical: true)
                ScrollView { content }.frame(height: 180)
            }
            .frame(maxHeight: 180, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.string("Dismiss"))
        }
        .padding(16)
        .frame(maxWidth: 460)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .task(id: notice.id) {
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            dismiss()
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: notice.title).font(.headline)
            if let message = notice.message { Text(verbatim: message) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
