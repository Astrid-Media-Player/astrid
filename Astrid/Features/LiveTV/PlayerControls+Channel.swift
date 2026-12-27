//
//  PlayerControls+Channel.swift
//  Astrid
//
//  What the player's control bar does differently on a TV channel.
//

import SwiftUI

extension PlayerControls {
    /// The channel shows no picture, so there is nothing to pause or adjust.
    var showsChannelMessage: Bool { model.channel?.message != nil }

    var hasSubtitleMenu: Bool {
        if showsChannelMessage { return false }
        guard let channel = model.channel, channel.isLive else { return true }
        return !channel.captions.isEmpty
    }

    func favouriteButton(_ channel: PlayerChannel) -> some View {
        let label = channel.isFavorite
            ? L10n.string("Remove channel from Favourites") : L10n.string("Add channel to Favourites")
        return Button { channel.onToggleFavorite() } label: {
            PhosphorIcon(name: channel.isFavorite ? .heartFill : .heart)
                .frame(width: 26, height: 26)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PlayerIconButtonStyle())
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("player-channel-favourite")
    }

    func previousChannelButton(_ channel: PlayerChannel) -> some View {
        episodeButton(
            .skipBack, label: L10n.string("Previous channel"), identifier: "player-previous-channel",
            enabled: channel.previousChannel != nil
        ) { switchChannel(channel.previousChannel) }
    }

    func nextChannelButton(_ channel: PlayerChannel) -> some View {
        episodeButton(
            .skipForward, label: L10n.string("Next channel"), identifier: "player-next-channel",
            enabled: channel.nextChannel != nil
        ) { switchChannel(channel.nextChannel) }
    }

    func switchChannel(_ target: TVChannel?) {
        controls.reveal()
        if let target { model.channel?.onWatch(target.id) }
    }
}

extension View {
    /// Dims a control as well as disabling it: the player's own button styles
    /// draw no disabled state.
    func playerControlDisabled(_ disabled: Bool) -> some View {
        self.disabled(disabled).opacity(disabled ? 0.45 : 1)
    }
}
