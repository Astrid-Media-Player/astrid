//
//  PointingHandCursorTests.swift
//  AstridTests
//

import AppKit
@testable import Astrid
import Testing

@MainActor
@Suite("Pointing hand cursor")
struct PointingHandCursorTests {
    @Test("An area re-enabled under a still pointer gets the hand back")
    func reenabledUnderPointer() {
        let picture = CursorView(isPointerInside: { _ in true })
        let dialogButton = CursorView(isPointerInside: { _ in true })
        defer {
            CursorStack.pop(picture)
            CursorStack.pop(dialogButton)
        }
        CursorStack.push(picture)

        picture.enabled = false
        #expect(!CursorStack.contains(picture))
        CursorStack.push(dialogButton)

        // The dialog's controls go after the picture is enabled again.
        picture.enabled = true
        CursorStack.pop(dialogButton)
        #expect(CursorStack.contains(picture))
    }

    @Test("An area re-enabled away from the pointer leaves the cursor alone")
    func reenabledAwayFromPointer() {
        let area = CursorView(isPointerInside: { _ in false })
        area.enabled = false
        area.enabled = true
        #expect(!CursorStack.contains(area))
    }

    @Test("Movement restores the hand when AppKit never reported entry")
    func movementWithoutEntry() throws {
        let area = CursorView(isPointerInside: { _ in false })
        defer { CursorStack.pop(area) }
        area.updateTrackingAreas()
        let options = try #require(area.trackingAreas.first).options
        #expect(options.contains(.mouseMoved))

        let move = try #require(NSEvent.mouseEvent(
            with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        area.enabled = false
        area.mouseMoved(with: move)
        #expect(!CursorStack.contains(area))

        area.enabled = true
        area.mouseMoved(with: move)
        #expect(CursorStack.contains(area))
    }
}
