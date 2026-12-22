//
//  PausedTimeoutDialog.swift
//  Astrid
//

import SwiftUI

/// The restrained notice shown after Silo ends a session left paused past the
/// administrator's timeout. It reuses Astrid's dialog card so it reads as part
/// of the player rather than a system alert.
struct PausedTimeoutDialog: View {
    let onResume: () -> Void

    var body: some View {
        AstridDialogTitle(L10n.string("Playback paused"))
        Text(L10n.string("Ready to continue watching?"))
            .font(AstridFont.primary(size: 14, weight: .regular))
            .foregroundStyle(AstridTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        AstridDialogActions {
            AstridDialogButton(label: L10n.string("Resume"), variant: .primary, action: onResume)
        }
    }
}
