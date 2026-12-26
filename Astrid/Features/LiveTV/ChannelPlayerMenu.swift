//
//  ChannelPlayerMenu.swift
//  Astrid
//
//  The player menu's lists for a TV channel.
//

import SwiftUI

/// The channels around this one with what is on now, opened on this one.
struct PlayerChannelList: View {
    let model: PlayerModel
    /// Acts, then closes the menu.
    let pick: (() -> Void) -> Void

    var body: some View {
        if let channel = model.channel { list(channel) }
    }

    private func list(_ channel: PlayerChannel) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(channel.lineup, id: \.channel.id) { item in
                        AstridMenuDialogRow(row: row(item, channel)) {
                            PlayerChannelBadge(mark: channel.mark(of: item.channel), server: model.artworkServer, size: 32)
                        }
                        .id(item.channel.id)
                    }
                }
            }
            .frame(height: 380)
            .onAppear { proxy.scrollTo(channel.id, anchor: .center) }
        }
        .accessibilityIdentifier("player-channel-list")
    }

    private func row(_ item: TVOnNowPage.Item, _ channel: PlayerChannel) -> AstridMenuRowModel {
        let isPlayable = item.channel.unplayable == nil
        let showing = item.now.flatMap { $0.program.isUnlisted ? nil : TVText.heading($0.program, $0.summary) }
        return AstridMenuRowModel(
            id: item.channel.id,
            title: [item.channel.number, item.channel.name].compactMap { $0 }.joined(separator: "  "),
            detail: isPlayable ? showing : L10n.string("Can't be played on this server"),
            isSelected: item.channel.id == channel.id, isEnabled: isPlayable,
            action: { pick { channel.onWatch(item.channel.id) } })
    }
}

/// The captions a live stream carries, which the player draws itself.
struct PlayerCaptionList: View {
    let model: PlayerModel
    let pick: (() -> Void) -> Void

    var body: some View {
        if let channel = model.channel { list(channel) }
    }

    private func list(_ channel: PlayerChannel) -> some View {
        VStack(spacing: 2) {
            AstridMenuDialogRow(row: AstridMenuRowModel(
                id: "off", title: L10n.string("Off"), detail: nil, isSelected: channel.selectedCaption == nil,
                isEnabled: true, action: { pick { channel.onSelectCaption(nil) } }))
            ForEach(channel.captions) { caption in
                AstridMenuDialogRow(row: AstridMenuRowModel(
                    id: String(caption.id), title: caption.name, detail: nil,
                    isSelected: channel.selectedCaption == caption.id, isEnabled: true,
                    action: { pick { channel.onSelectCaption(caption.id) } }))
            }
        }
        .accessibilityIdentifier("player-caption-menu")
    }
}
