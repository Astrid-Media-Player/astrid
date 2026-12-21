//
//  AstridApp.swift
//  Astrid
//
//  Created by Lewis Larsen on 13/12/2026.
//

import AppKit
import SwiftData
import SwiftUI

@main
struct AstridApp: App {
    @NSApplicationDelegateAdaptor(MainWindowDelegate.self) private var mainWindowDelegate

    init() {
        // Nunito is bundled and registered before any view draws, so the whole
        // app — the player chrome included — uses Astrid's own face rather
        // than SF Pro.
        NunitoFont.register()
        // The interface language the last profile's `ui.app_language` applied
        // is written to `AppleLanguages` before any string is looked up, so
        // the launch — SwiftUI literals, `String(localized:)` and the web
        // view's own locale — opens in the same language while Silo answers.
        // The acting profile's stored preference is re-read with the profile.
        MainActor.assumeIsolated {
            _ = AppLanguageEnvironment.shared
        }
    }

    var sharedModelContainer: ModelContainer = {
        let schema = Schema(versionedSchema: AstridSchemaV4.self)
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, migrationPlan: AstridMigration.self, configurations: [modelConfiguration])
        } catch {
            // Showing nothing is worse than stopping here: the app has no data
            // to show, and a half-working screen would hide that.
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    static let minimumContentSize = CGSize(width: 900, height: 640)

    var body: some Scene {
        // Astrid is a single-window app: connecting to a server and signing in
        // happen in one place. `Window` says so, where `WindowGroup` answers
        // ⌘N and restore with more windows. On macOS 27 a `WindowGroup` opened
        // three titled windows at launch before any app code ran; one declared
        // window cannot.
        // The redirect from a native sign-in reaches the app delegate directly,
        // so the scene needs no external-event routing; declaring one only
        // suppresses the scene here.
        Window("Astrid", id: Self.mainWindowID) {
            ContentView(windowDelegate: mainWindowDelegate)
                .containerBackground(AstridTokens.background, for: .window)
                .tint(AstridTokens.accent)
                .frame(minWidth: Self.minimumContentSize.width, minHeight: Self.minimumContentSize.height)
        }
        .windowResizability(.contentMinSize)
        // Where the window starts before it is zoomed to the screen.
        .defaultSize(Self.minimumContentSize)
        .modelContainer(sharedModelContainer)
        .commands {
            // The single window is the only one, so New Window would either do
            // nothing or open a second copy of the same screen.
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button(L10n.string("About Astrid")) {
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.alignment = .center
                    let credits = NSAttributedString(
                        string: L10n.string("Astrid is an independent macOS client for Silo Server. Browse your movies and TV shows and pick up where you left off."),
                        attributes: [
                            .paragraphStyle: paragraph,
                            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                            .foregroundColor: NSColor.labelColor
                        ]
                    )
                    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
                }
            }
            // The Astrid menu: app-level actions. Session actions (Settings,
            // Switch Profile, Sign Out) live in the in-app account menu.
            CommandGroup(after: .appInfo) {
                Divider()
                Button(L10n.string("Restart Astrid")) {
                    AppRestart.restart()
                }
                .keyboardShortcut("r", modifiers: [.command, .option])
            }
            // The structured Silo API diagnostic report for the recent
            // exchanges, redacted of credentials, for pasting into a bug
            // report. The same details are in Xcode's console under the
            // `lewislarsen.Astrid` subsystem, category `api`.
            CommandGroup(replacing: .help) {
                Button(L10n.string("Astrid Help")) {
                    _ = NSWorkspace.shared.open(Self.astridHelpURL)
                }
                Button(L10n.string("Silo Server Website")) {
                    _ = NSWorkspace.shared.open(Self.siloServerWebsiteURL)
                }
                Divider()
                Button(L10n.string("Copy Silo API Diagnostics")) {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(SiloDiagnostics.shared.copyableReport(), forType: .string)
                }
            }
        }
    }

    /// Identifies the one window an external event (a sign-in redirect) may
    /// bring forward.
    static let mainWindowID = "main"

    /// Astrid's Help destination: the project's GitHub repository.
    static let astridHelpURL = URL(string: "https://github.com/Astrid-Media-Player/astrid")!

    /// Silo Server's website, the server Astrid connects to.
    static let siloServerWebsiteURL = URL(string: "https://siloserver.org/")!
}
