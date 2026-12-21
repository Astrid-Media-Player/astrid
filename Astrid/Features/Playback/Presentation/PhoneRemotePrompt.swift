import SwiftUI

extension PlaybackStage {
    var remoteTarget: ObjectIdentifier? {
        currentRequest == nil ? nil : phoneRemote.target(for: model)
    }

    func updatePhoneRemote() {
        guard remoteTarget != nil, let model, let currentRequest else {
            phoneRemote.stop()
            return
        }
        phoneRemote.start(model: model, url: currentRequest.scope.baseURL)
    }
}

struct PhoneRemotePrompt: ViewModifier {
    @Bindable var remote: PhoneRemote

    func body(content: Content) -> some View {
        content.alert(L10n.string("Allow this phone to control playback?"), isPresented: Binding(
            get: { remote.request != nil },
            set: { if !$0 { remote.request = nil } }
        ), presenting: remote.request) { request in
            Button(L10n.string("Deny"), role: .cancel) { remote.respond(to: request.id, allow: false) }
            Button(L10n.string("Allow")) { remote.respond(to: request.id, allow: true) }
        } message: { request in
            Text(L10n.string(
                "Allow {address} to see and control this title only if you just connected on a trusted network.",
                arguments: ["address": request.address]))
        }
        .alert(L10n.string("Astrid couldn’t read or save the Silo Remote setting."), isPresented: $remote.preferenceFailed) {
            Button(L10n.string("OK")) {}
        }
        .alert(L10n.string("Silo Remote couldn’t start. Check Local Network access in System Settings."), isPresented: $remote.failed) {
            Button(L10n.string("OK")) {}
        }
    }
}
