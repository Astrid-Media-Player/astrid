//
//  PlaybackFailureAlert.swift
//  Astrid
//

import SwiftUI

extension View {
    /// Says why a title would not start, beside the page the person pressed
    /// Play on, rather than opening a player window onto nothing.
    func playbackFailureAlert(_ message: Binding<String?>) -> some View {
        alert(L10n.string("Playback could not start"), isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button(L10n.string("OK"), role: .cancel) { message.wrappedValue = nil }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
