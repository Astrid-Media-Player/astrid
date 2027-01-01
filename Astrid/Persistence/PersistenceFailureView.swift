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
            PersistenceFailureView(failure: failure) {
                startup = AstridPersistence.open()
            }
        }
    }
}

struct PersistenceFailureView: View {
    typealias Recommendation = AstridPersistenceRecovery.Recommendation

    let failure: AstridPersistenceFailure
    let retry: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var recommendation: Recommendation?
    @State private var detailsExpanded = false
    @State private var working = false
    @State private var copiedDetails = false
    @State private var recoveryError: String?
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.string("Let’s get Astrid ready"))
                        .font(AstridFont.text(.title2, weight: .semibold))
                        .foregroundStyle(AstridTokens.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(message)
                }
            }
            if let explanation, !working {
                Text(L10n.string(
                    "Recovery only changes what Astrid saves on this Mac, like your server list and subtitle timing. "
                        + "Your library and watch history on Silo stay the same."))
                Text(explanation)
            }
            if recommendation != nil, !working {
                details
            }
            HStack(spacing: 12) {
                Spacer()
                AstridDialogButton(label: L10n.string("Quit Astrid"), variant: .subtle) {
                    NSApp.terminate(nil)
                }
                if explanation != nil, !working {
                    AstridDialogButton(label: L10n.string("Try Again"), action: reopen)
                }
                AstridDialogButton(label: actionTitle, variant: .primary, action: recover)
                    .disabled(working || recommendation == nil)
                    .opacity(working || recommendation == nil ? 0.5 : 1)
            }
        }
        .font(AstridFont.text(.caption))
        .foregroundStyle(AstridTokens.textSecondary)
        .padding(32)
        .frame(minWidth: 620, maxWidth: 760, maxHeight: .infinity, alignment: .center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AstridTokens.background)
        .animation(reduceMotion ? nil : AstridTokens.disclosureMotion, value: detailsExpanded)
        .announces(message)
        .task(id: attempt) { await checkBackups() }
    }

    private var details: some View {
        DisclosureGroup(L10n.string("Technical details"), isExpanded: $detailsExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView {
                    Text(diagnostics)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 130)
                .background(AstridTokens.surfaceInset)
                .clipShape(RoundedRectangle(cornerRadius: AstridTokens.radiusMd))
                AstridDialogButton(
                    label: copiedDetails ? L10n.string("Copied") : L10n.string("Copy Details")
                ) {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(diagnostics, forType: .string)
                    copiedDetails = true
                }
            }
        }
    }

    private var diagnostics: String {
        failure.diagnosticDetails + (recoveryError.map { "\nRecovery: \($0)" } ?? "")
    }

    private var message: String {
        if working { return actionTitle }
        if recommendation == nil { return L10n.string("Checking for a compatible backup…") }
        if recoveryError != nil {
            return L10n.string(
                "Astrid couldn’t finish recovery. Your original files are safe. "
                    + "Check your available disk space and try again.")
        }
        switch failure.kind {
        case .newerOrUnknownSchema:
            return L10n.string(
                "This version of Astrid can’t use your saved data. Open a newer version to keep your latest changes.")
        case .backupFailed:
            return L10n.string(
                "Astrid needs space and permission to save a backup. Check your disk space and folder permissions, then try again.")
        case .storeLocked:
            return L10n.string("Quit the other copy of Astrid, then try again.")
        case .storeUnavailable, .unknown:
            return L10n.string("Astrid couldn’t open your saved data. Check your available disk space and try again.")
        }
    }

    private var explanation: String? {
        switch recommendation {
        case .restore(_, let date):
            L10n.string(
                "We’ll keep your current files separately. The backup is from {date}. "
                    + "Later changes, including any unsynced progress, won’t appear.",
                arguments: ["date": date.formatted(
                    Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10nFormat.locale))])
        case .startFresh:
            L10n.string(
                "No compatible backup was found. You can start fresh and add your servers again. "
                    + "Unsynced progress won’t carry over. We’ll keep your current files separately.")
        case .retry, nil: nil
        }
    }

    private var actionTitle: String {
        switch recommendation {
        case nil: return L10n.string("Checking…")
        case .retry: return L10n.string("Try Again")
        case .restore: return working ? L10n.string("Restoring your backup…") : L10n.string("Restore Backup")
        case .startFresh: return working ? L10n.string("Starting fresh…") : L10n.string("Start Fresh")
        }
    }

    private func checkBackups() async {
        guard AstridPersistence.ownsStore else {
            recommendation = .retry
            return
        }
        do {
            let result = try await Task.detached(priority: .userInitiated) { [failure] in
                try AstridPersistenceRecovery.recommendation(for: failure)
            }.value
            if !Task.isCancelled { recommendation = result }
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        copiedDetails = false
        recoveryError = error.localizedDescription
        recommendation = .retry
    }

    private func reopen() {
        copiedDetails = false
        recoveryError = nil
        recommendation = nil
        retry()
        attempt += 1
    }

    private func recover() {
        guard !working, let recommendation else { return }
        guard recommendation != .retry, let store = failure.storeURL else {
            reopen()
            return
        }
        working = true
        Task {
            defer { working = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try AstridPersistenceRecovery.perform(recommendation, for: store)
                }.value
                reopen()
            } catch {
                report(error)
            }
        }
    }
}
