//
//  PersistenceFailureView.swift
//  Astrid
//
//  The controlled startup screen shown when the local SwiftData store cannot
//  be opened. It explains what happened, preserves the store, exposes the
//  underlying error for diagnostics and offers a retry without hiding data.
//

import AppKit
import SwiftData
import SwiftUI

/// Hosts either the normal app content with its model container or the
/// startup failure screen. The container is never replaced with an in-memory
/// fallback: a store failure stays visible until it is resolved.
struct PersistenceRoot: View {
    let windowDelegate: MainWindowDelegate?
    @State private var startup: AstridPersistenceStartup

    init(startup: AstridPersistenceStartup, windowDelegate: MainWindowDelegate?) {
        _startup = State(initialValue: startup)
        self.windowDelegate = windowDelegate
    }

    var body: some View {
        switch startup {
        case .ready(let container):
            ContentView(windowDelegate: windowDelegate)
                .modelContainer(container)
        case .failed(let failure):
            PersistenceFailureView(
                failure: failure,
                retry: {
                    startup = AstridPersistence.open()
                },
                recover: {
                    guard let storeURL = failure.storeURL else {
                        throw AstridPersistenceRecoveryError(
                            message: L10n.string("The local database location is unavailable."))
                    }
                    _ = try AstridPersistenceRecovery.restoreLatestValidBackup(for: storeURL)
                    startup = AstridPersistence.open()
                })
        }
    }
}

struct PersistenceFailureView: View {
    let failure: AstridPersistenceFailure
    let retry: () -> Void
    let recover: () throws -> Void
    private let recoveryAvailable: Bool

    @State private var copiedDetails = false
    @State private var recoveryError: String?

    init(
        failure: AstridPersistenceFailure,
        retry: @escaping () -> Void,
        recover: @escaping () throws -> Void = {}
    ) {
        self.failure = failure
        self.retry = retry
        self.recover = recover
        self.recoveryAvailable = Self.canRecover(failure)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "exclamationmark.triangle")
                    .font(AstridFont.symbol(size: 26, weight: .medium))
                    .foregroundStyle(AstridTokens.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.string("Astrid couldn't open its local database"))
                        .font(AstridFont.primary(size: 22, weight: .semibold))
                        .foregroundStyle(AstridTokens.textPrimary)
                    Text(message)
                        .font(AstridFont.primary(size: 14, weight: .regular))
                        .foregroundStyle(AstridTokens.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.string("Diagnostic details"))
                    .font(AstridFont.primary(size: 13, weight: .semibold))
                    .foregroundStyle(AstridTokens.textSecondary)
                ScrollView {
                    Text(failure.diagnosticDetails)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(AstridTokens.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(minHeight: 130, maxHeight: 220)
                .background(AstridTokens.surfaceInset)
                .clipShape(RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                        .stroke(AstridTokens.border, lineWidth: 1)
                )
            }

            HStack(spacing: 12) {
                AstridDialogButton(
                    label: copiedDetails ? L10n.string("Copied") : L10n.string("Copy Error Details"),
                    variant: .standard,
                    action: copyDetails
                )
                if recoveryAvailable {
                    AstridDialogButton(
                        label: L10n.string("Restore Latest Backup"),
                        variant: .standard,
                        action: restoreBackup
                    )
                }
                Spacer(minLength: 0)
                AstridDialogButton(label: L10n.string("Quit Astrid"), variant: .subtle) {
                    NSApp.terminate(nil)
                }
                AstridDialogButton(label: L10n.string("Try Again"), variant: .primary, action: retry)
            }
            if let recoveryError {
                Text(recoveryError)
                    .font(AstridFont.primary(size: 12, weight: .regular))
                    .foregroundStyle(AstridTokens.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(32)
        .frame(minWidth: 620, maxWidth: 760, maxHeight: .infinity, alignment: .center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AstridTokens.background)
        .onChange(of: failure) { _, _ in
            copiedDetails = false
            recoveryError = nil
        }
    }

    private var message: String {
        switch failure.kind {
        case .newerOrUnknownSchema:
            L10n.string(
                "This database was created by a newer version of Astrid, or its schema isn't recognised by this build. "
                    + "Your data has not been changed. Install the Astrid version that created it, or restore this database "
                    + "from a backup before continuing."
            )
        case .backupFailed:
            L10n.string(
                "Astrid couldn't back up its local database before migrating it. Free up disk space or check "
                    + "Application Support permissions, then try again. Your existing data has not been changed."
            )
        case .storeLocked:
            L10n.string(
                "Another Astrid process has this database open. Quit the other Astrid window or process, then try again. "
                    + "Your data has not been deleted or replaced."
            )
        case .storeUnavailable:
            L10n.string(
                "Astrid couldn't open or migrate its local database. It may be damaged, locked, unreadable, "
                    + "or unable to migrate safely. "
                    + "Check that the disk has free space and that Astrid has permission to write to its Application "
                    + "Support folder. Your data has not been deleted or replaced."
            )
        case .unknown:
            L10n.string(
                "Astrid couldn't open its local database. Your data has not been deleted or replaced. "
                    + "Copy the diagnostic details below before trying again."
            )
        }
    }

    private func copyDetails() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(failure.diagnosticDetails, forType: .string)
        copiedDetails = true
    }

    private func restoreBackup() {
        do {
            try recover()
            recoveryError = nil
        } catch {
            recoveryError = error.localizedDescription
        }
    }

    private static func canRecover(_ failure: AstridPersistenceFailure) -> Bool {
        guard let storeURL = failure.storeURL else { return false }
        switch failure.kind {
        case .storeUnavailable, .backupFailed, .unknown:
            return !AstridPersistenceBackup.validBackups(for: storeURL).isEmpty
        case .newerOrUnknownSchema, .storeLocked:
            return false
        }
    }
}
