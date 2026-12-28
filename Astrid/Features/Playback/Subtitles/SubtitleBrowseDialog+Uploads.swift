//
//  SubtitleBrowseDialog+Uploads.swift
//  Astrid
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SubtitleBrowseDialog {
    // MARK: - Drop handling

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !browser.isBusy else { return false }
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard let provider = fileProviders.first else {
            browser.dropUnsupportedContent()
            return true
        }
        browser.setDropTargeted(true)
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL? = {
                if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                if let url = item as? URL { return url }
                if let string = item as? String { return URL(string: string) }
                return nil
            }()
            Task { @MainActor in
                browser.setDropTargeted(false)
                guard let url else {
                    browser.dropUnsupportedContent()
                    return
                }
                browser.dropFiles([url])
            }
        }
        return true
    }

    /// Shown while a file is dragged over the dialog: the whole content
    /// becomes a highlighted drop target that says what dropping does.
    var dropOverlay: some View {
        VStack(spacing: 10) {
            PhosphorIcon(name: .subtitles)
                .frame(width: 30, height: 30)
                .foregroundStyle(AstridTokens.accent)
            Text(L10n.string("Drop to add a subtitle"))
                .font(AstridFont.text(.headline, weight: .semibold))
                .foregroundStyle(AstridTokens.textPrimary)
            Text(String(localized: "Adds the subtitle to \(title) and turns it on right away."))
                .font(AstridFont.text(.caption2))
                .foregroundStyle(AstridTokens.textSecondary)
                .multilineTextAlignment(.center)
            Text(String(localized: "Supported: \(SubtitleFileFormat.supportedExtensions)"))
                .font(AstridFont.text(.caption2))
                .foregroundStyle(AstridTokens.textTertiary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AstridTokens.radiusLg, style: .continuous)
                .fill(AstridTokens.accentSoft)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AstridTokens.radiusLg, style: .continuous)
                .strokeBorder(AstridTokens.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
        )
        .accessibilityIdentifier("subtitle-browse-drop-overlay")
    }

    // MARK: - Upload card

    var uploadSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionTitle(L10n.string("Upload a subtitle file"))
            VStack(alignment: .leading, spacing: 12) {
                uploadZone
                if let notice = browser.multipleFilesNotice, browser.uploadError == nil {
                    Text(notice)
                        .font(AstridFont.text(.caption2))
                        .foregroundStyle(AstridTokens.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("subtitle-browse-multiple-files")
                }
                if let error = browser.uploadError {
                    HStack(alignment: .top, spacing: 8) {
                        PhosphorIcon(name: .warningCircle)
                            .frame(width: 14, height: 14)
                            .foregroundStyle(AstridTokens.danger)
                        Text(error)
                            .font(AstridFont.text(.caption2))
                            .foregroundStyle(AstridTokens.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        DialogIconButton(icon: .xmark, size: 11, frame: 22, label: L10n.string("Dismiss")) {
                            browser.clearUploadError()
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(AstridTokens.dangerSoft)
                    .clipShape(RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous))
                    .accessibilityIdentifier("subtitle-browse-upload-error")
                }
            }
        }
    }

    @ViewBuilder
    var uploadZone: some View {
        if case .uploading(let filename, let phase, let fraction) = browser.uploadState {
            uploadingRow(filename: filename, phase: phase, fraction: fraction)
        } else {
            HStack(spacing: 12) {
                PhosphorIcon(name: .subtitles)
                    .frame(width: 20, height: 20)
                    .foregroundStyle(AstridTokens.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("Drag a subtitle file here, or"))
                        .font(AstridFont.text(.caption))
                        .foregroundStyle(AstridTokens.textSecondary)
                    Text(L10n.string("SRT, VTT, ASS, SSA or SUB · up to 5 MB"))
                        .font(AstridFont.text(.caption2))
                        .foregroundStyle(AstridTokens.textTertiary)
                }
                Spacer(minLength: 8)
                browseFilesButton
            }
            .padding(.horizontal, 14)
            .frame(height: 68)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                    .fill(AstridTokens.surfaceInset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                    .strokeBorder(AstridTokens.border, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
            .accessibilityIdentifier("subtitle-browse-drop-zone")
        }
    }

    var browseFilesButton: some View {
        Button {
            presentFilePicker()
        } label: {
            Text(L10n.string("Browse Files…"))
                .font(AstridFont.text(.caption, weight: .medium))
                .foregroundStyle(AstridTokens.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(
                    RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                        .fill(isBrowseFilesHovered ? AstridTokens.surfaceActive : AstridTokens.surfaceRaised)
                )
        }
        .buttonStyle(.plain)
        .disabled(browser.isBusy)
        .onHover { isBrowseFilesHovered = $0 }
        .pointingHand(!browser.isBusy)
        .animation(.easeInOut(duration: 0.12), value: isBrowseFilesHovered)
        .help(L10n.string("Choose a subtitle file"))
        .accessibilityIdentifier("subtitle-browse-browse-files")
    }

    /// Opens the native macOS open panel, restricted to the subtitle formats
    /// Silo accepts. One file at a time: the upload contract (and the
    /// activation handoff) handles one subtitle per request.
    func presentFilePicker() {
        guard !isFilePickerOpen, !browser.isBusy else { return }
        isFilePickerOpen = true
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if let srt = UTType(filenameExtension: "srt") {
            panel.allowedContentTypes = [
                srt,
                .plainText,
                UTType(filenameExtension: "vtt") ?? .plainText,
                UTType(filenameExtension: "ass") ?? .plainText,
                UTType(filenameExtension: "ssa") ?? .plainText,
                UTType(filenameExtension: "sub") ?? .plainText
            ]
        }
        panel.message = String(localized: "Choose a subtitle file to add to \(title)")
        panel.prompt = L10n.string("Add subtitle")
        NSApp.activate(ignoringOtherApps: true)
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            isFilePickerOpen = false
            guard response == .OK, let url = panel.url else { return }
            browser.upload(url)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }

    func uploadingRow(
        filename: String, phase: SubtitleBrowseModel.UploadPhase, fraction: Double?
    ) -> some View {
        let progress = fraction ?? measuredFraction(phase: phase)
        return HStack(spacing: 12) {
            if progress == nil {
                LoadingSpinner(size: .inline)
                    .foregroundStyle(AstridTokens.textPrimary)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(phaseLabel(phase))
                        .font(AstridFont.text(.caption, weight: .medium))
                        .foregroundStyle(AstridTokens.textPrimary)
                    if let fraction = progress, fraction < 1 {
                        Text("\(Int((fraction * 100).rounded()))%")
                            .font(AstridFont.text(.caption2, weight: .medium).monospacedDigit())
                            .foregroundStyle(AstridTokens.textSecondary)
                    }
                }
                if let fraction = progress {
                    uploadProgressBar(fraction)
                }
                Text(filename)
                    .font(AstridFont.text(.caption2))
                    .foregroundStyle(AstridTokens.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 68)
        .background(
            RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                .fill(AstridTokens.accentSoft)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(phaseLabel(phase))
        .accessibilityIdentifier("subtitle-browse-uploading")
    }

    /// Only the transfer phase can report a real fraction.
    func measuredFraction(phase: SubtitleBrowseModel.UploadPhase) -> Double? {
        if phase == .uploading {
            if case .uploading(_, _, let fraction) = browser.uploadState { return fraction }
        }
        return nil
    }

    func phaseLabel(_ phase: SubtitleBrowseModel.UploadPhase) -> String {
        switch phase {
        case .preparing: L10n.string("Preparing subtitle…")
        case .uploading: L10n.string("Uploading subtitle…")
        case .loadingIntoPlayer: L10n.string("Loading into player…")
        case .activating: L10n.string("Activating subtitle…")
        }
    }

    func uploadProgressBar(_ fraction: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(AstridTokens.scrubberTrack)
                Capsule()
                    .fill(AstridTokens.accent)
                    .frame(width: max(4, geometry.size.width * fraction))
            }
        }
        .frame(height: 4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: fraction)
        .accessibilityHidden(true)
    }
}
