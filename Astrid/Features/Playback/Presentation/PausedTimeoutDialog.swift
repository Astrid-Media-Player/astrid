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
        Text(L10n.string("Your server ended playback after a long pause. Resume to carry on where you left off."))
            .font(AstridFont.text(.caption))
            .foregroundStyle(AstridTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        AstridDialogActions {
            AstridDialogButton(label: L10n.string("Resume"), variant: .primary, action: onResume)
        }
    }
}
