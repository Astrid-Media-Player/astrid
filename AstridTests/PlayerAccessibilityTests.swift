//
//  PlayerAccessibilityTests.swift
//  AstridTests
//
//  What the native player offers the keyboard and VoiceOver.
//

import AppKit
import SwiftUI
import Testing

@testable import Astrid

@MainActor
struct PlayerArrivalTests {
    @Test(arguments: [false, true])
    func usesTheIncomingShapeForMotion(isAudiobook: Bool) {
        let full = PlayerArrival(mode: .full, isAudiobook: isAudiobook, reduceMotion: false)
        let mini = PlayerArrival(mode: .mini, isAudiobook: isAudiobook, reduceMotion: false)

        #expect(full.anchor == (isAudiobook ? .bottom : .bottomTrailing))
        #expect(full.transform(at: 0).scale < 1)
        #expect(full.transform(at: 1) == .identity)

        #expect(mini.transform(at: 0).offset == (isAudiobook ? 24 : 0))
        #expect(mini.transform(at: 1) == .identity)
    }

    @Test(arguments: [PlaybackStageMode.full, .mini], [false, true])
    func reduceMotionShowsTheDestinationImmediately(mode: PlaybackStageMode, isAudiobook: Bool) {
        let arrival = PlayerArrival(mode: mode, isAudiobook: isAudiobook, reduceMotion: true)

        #expect(arrival == .immediate)
        #expect(arrival.transform(at: 0) == .identity)
    }
}

@MainActor
struct DialogTransitionTests {
    @Test
    func largeSheetsScaleLessAndBothSizesSettleAtFullSize() {
        let sheet = DialogTransition(size: .sheet, reduceMotion: false)
        let card = DialogTransition(size: .compact, reduceMotion: false)
        #expect(sheet.transform(for: .willAppear).scale > card.transform(for: .willAppear).scale)
        for motion in [sheet, card] {
            #expect(motion.transform(for: .willAppear).offset > 0)
            #expect(motion.transform(for: .identity) == (1, 0))
            #expect(motion.transform(for: .didDisappear) == (0.985, 4))
            #expect(motion.exitDuration == 0.15)
        }
    }

    @Test
    func reduceMotionFadesTheCardAndBackdropTogetherWithoutMoving() {
        for size in [DialogTransition.Size.sheet, .compact] {
            let motion = DialogTransition(size: size, reduceMotion: true)
            #expect(motion.fadeDuration == 0.12)
            #expect(motion.scrimDuration == motion.fadeDuration)
            #expect(motion.exitDuration == motion.fadeDuration)
            for phase in [TransitionPhase.willAppear, .identity, .didDisappear] {
                #expect(motion.transform(for: phase) == (1, 0))
            }
        }
    }
}

@MainActor
struct DialogFocusTests {
    private func controls(_ count: Int, preferred: Int? = nil) -> [DialogFocus.Control] {
        (0..<count).map { DialogFocus.Control(id: UUID(), isPreferred: $0 == preferred) }
    }

    @Test
    func aDialogStartsOnItsSelectedRow() {
        let focus = DialogFocus()
        focus.controls = controls(3, preferred: 1)
        focus.start()
        #expect(focus.target == focus.controls[1].id)
        #expect(!focus.showsRing)

        let plain = DialogFocus()
        plain.controls = controls(2)
        plain.start()
        #expect(plain.target == plain.controls[0].id)
    }

    @Test
    func theArrowsGoRoundEveryControlAndShowTheRing() {
        let focus = DialogFocus()
        focus.controls = controls(3)
        focus.start()
        focus.move(by: -1)
        #expect(focus.target == focus.controls[2].id)
        #expect(focus.showsRing)
        focus.move(by: 1)
        #expect(focus.target == focus.controls[0].id)
    }

    /// Opening a settings section replaces the rows below it.
    @Test
    func aControlThatWentAwayDoesNotStopTheArrows() {
        let focus = DialogFocus()
        focus.controls = controls(2)
        focus.start()
        focus.controls = controls(2)
        focus.move(by: 1)
        #expect(focus.target == focus.controls[0].id)
        focus.controls = []
        focus.move(by: 1)
    }
}

/// The dialog in a window of its own, answering real key events.
@MainActor
@Suite(.serialized)
struct DialogKeyboardTests {
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    private func press(_ code: UInt16, _ characters: String, in window: NSWindow) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
    }

    @Test
    func aPlayerMenuIsUsableWithTheKeyboardAlone() async throws {
        var picked: [String] = []
        var dismissed = 0
        func row(_ id: String, isSelected: Bool = false) -> AstridMenuDialogRow<EmptyView> {
            AstridMenuDialogRow(row: AstridMenuRowModel(
                id: id, title: id, detail: nil, isSelected: isSelected, isEnabled: true, action: { picked.append(id) }))
        }
        let dialog = AstridDialogScrim(isPresented: true, onDismiss: { dismissed += 1 }, content: {
            VStack {
                row("Off")
                row("English", isSelected: true)
                row("French")
            }
        })
        let window = KeyWindow(
            contentRect: CGRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: dialog)
        // Never shown or closed: the app quits when its last window closes, which
        // would end the test run.

        try await Task.sleep(for: .milliseconds(200))
        try press(36, "\r", in: window)
        try await Task.sleep(for: .milliseconds(100))
        #expect(picked == ["English"])
        try press(125, "\u{F701}", in: window)
        try await Task.sleep(for: .milliseconds(100))
        try press(49, " ", in: window)
        try await Task.sleep(for: .milliseconds(100))
        #expect(picked == ["English", "French"])
        try press(53, "\u{1B}", in: window)
        try await Task.sleep(for: .milliseconds(100))
        #expect(dismissed == 1)
    }
}

@MainActor
struct PlayerSpokenTextTests {
    @Test
    func volumeIsReadAsAPercentageOrMuted() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(volume: 0.5, isMuted: false)
        #expect(model.spokenVolume.contains("50"))
        model.update(volume: 0.5, isMuted: true)
        #expect(model.spokenVolume == L10n.string("Muted"))
    }

    @Test
    func aSubtitleResultSaysWhatIsHappeningToIt() {
        let row = SubtitleBrowseModel.ResultRow(
            result: SubtitleSearchResult(id: "a", provider: "subdl", language: "en"),
            index: 0, isExactReleaseMatch: false, isDuplicate: false)
        func text(_ state: SubtitleBrowseModel.ResultState) -> String {
            SubtitleResultRow(row: row, state: state, isDisabled: false, onSelect: {}).accessibilityText
        }
        #expect(text(.retrieving).contains(L10n.string("Adding subtitle")))
        #expect(text(.activationFailed("The file is empty.")).contains("The file is empty."))
        #expect(text(.unconfirmed).contains(SubtitleResultRow.unconfirmedText))
        #expect(!text(.idle).contains(L10n.string("Adding subtitle")))
    }

    @Test
    func aTitleOffersItsSubtitleAndSettingsMenus() {
        let model = PlayerModel(title: "T", subtitle: nil)
        #expect(model.offersSubtitleMenu)
        #expect(model.offersSettingsMenu)
    }
}

struct InterfaceZoomTests {
    @Test
    func stepsRunFromActualSizeToTwice() {
        #expect(InterfaceZoom.step(from: 1, by: 1) == 1.1)
        #expect(InterfaceZoom.step(from: 1, by: -1) == nil)
        #expect(InterfaceZoom.step(from: 2, by: 1) == nil)
        #expect(InterfaceZoom.step(from: 1.3, by: -1) == 1.25)
    }

    @Test
    func aStoredValueStaysInRange() {
        #expect(InterfaceZoom.validated(0) == 1)
        #expect(InterfaceZoom.validated(9) == 2)
        #expect(InterfaceZoom.validated(.nan) == 1)
        #expect(InterfaceZoom.validated(1.5) == 1.5)
    }
}
