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
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PhosphorIcon(name: notice.warning ? .warning : .info)
                .frame(width: 18, height: 18)
                .foregroundStyle(notice.warning ? AstridTokens.warning : AstridTokens.textSecondary)
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                content.fixedSize(horizontal: false, vertical: true)
                ScrollView { content }.frame(height: 180)
            }
            .frame(maxHeight: 180, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            DialogIconButton(icon: .xmark, size: 11, frame: 22, label: L10n.string("Dismiss"), action: dismiss)
        }
        .padding(16)
        .frame(maxWidth: 460)
        .background(
            AstridTokens.surfaceOverlay,
            in: RoundedRectangle(cornerRadius: AstridTokens.radiusLg, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
        .padding(.horizontal)
        .announces([notice.title, notice.message].compactMap(\.self).joined(separator: ". "))
        .task(id: notice.id) {
            // Finding it with VoiceOver can take longer than it would stay.
            guard !usesVoiceOver else { return }
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            dismiss()
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: notice.title)
                .font(AstridFont.text(.callout, weight: .semibold))
                .foregroundStyle(AstridTokens.textPrimary)
            if let message = notice.message {
                Text(verbatim: message)
                    .font(AstridFont.text(.caption))
                    .foregroundStyle(AstridTokens.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
