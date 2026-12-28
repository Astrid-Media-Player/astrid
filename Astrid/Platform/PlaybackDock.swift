import AppKit

/// A whole percentage prevents redrawing the Dock icon on every clock tick.
enum PlaybackDock {
    static func percent(for model: PlayerModel?) -> Int? {
        guard let model, model.stage.isActivePlayback || model.stage == .paused,
              let duration = model.durationSeconds, duration.isFinite, duration > 0,
              model.positionSeconds.isFinite else { return nil }
        return Int(min(1, max(0, model.positionSeconds / duration)) * 100)
    }

    static func resumeCard(in rows: [HomeSection]) -> CatalogCard? {
        rows.first { $0.sectionType == "continue_watching" }?.items.first(where: \.isPlayable)
    }

    static func update(_ percent: Int?) {
        let tile = NSApp.dockTile
        if let percent {
            let icon = tile.contentView as? PlaybackDockIcon ?? PlaybackDockIcon(frame: NSRect(origin: .zero, size: tile.size))
            icon.percent = percent
            if tile.contentView !== icon { tile.contentView = icon }
        } else {
            guard tile.contentView is PlaybackDockIcon else { return }
            tile.contentView = nil
        }
        tile.display()
    }
}

private final class PlaybackDockIcon: NSView {
    var percent = 0

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        let width = bounds.width
        let track = NSRect(x: width * 0.12, y: width * 0.085, width: width * 0.76, height: width * 0.095)
        let radius = track.height / 2
        NSColor.black.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()
        let inner = track.insetBy(dx: width * 0.02, dy: width * 0.02)
        let bar = NSBezierPath(roundedRect: inner, xRadius: radius, yRadius: radius)
        NSColor.white.withAlphaComponent(0.28).setFill()
        bar.fill()
        bar.addClip()
        NSColor.white.setFill()
        NSRect(x: inner.minX, y: inner.minY, width: inner.width * CGFloat(percent) / 100, height: inner.height).fill()
    }
}

extension MainWindowDelegate {
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let controller = dockController, controller.currentStage == .home else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            return item
        }

        if let model = controller.playback.model {
            if model.stage.isActivePlayback || model.stage == .paused, model.canTogglePlayback {
                let label = model.wantsToPlay ? L10n.string("Pause") : L10n.string("Resume")
                add(label, #selector(toggleDockPlayback)).representedObject = model
            }
            _ = add(L10n.string("Show Player"), #selector(showDockPlayer))
        } else if !controller.isServerUnavailable, let card = controller.dockResumeCard {
            let label = L10n.string("Continue Watching {title}", arguments: ["title": card.title])
            add(label, #selector(resumeDockTitle(_:))).representedObject = card.id
        }
        // Browsing needs the server; a player that is still open does not.
        guard !controller.isServerUnavailable else { return menu.numberOfItems > 0 ? menu : nil }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        _ = add(L10n.string("Search"), #selector(searchFromDock))
        _ = add(L10n.string("Favourites"), #selector(favouritesFromDock))
        return menu
    }

    @objc private func toggleDockPlayback(_ sender: NSMenuItem) {
        guard let model = sender.representedObject as? PlayerModel, dockController?.playback.model === model,
              model.stage.isActivePlayback || model.stage == .paused else { return }
        model.togglePlayback()
    }

    @objc private func showDockPlayer() {
        bringWindowForward()
        dockController?.playback.expand()
    }

    @objc private func resumeDockTitle(_ sender: NSMenuItem) {
        guard let controller = dockController, controller.currentStage == .home,
              controller.playback.model == nil, let card = controller.dockResumeCard,
              sender.representedObject as? String == card.id else { return }
        bringWindowForward()
        if card.isSeries {
            controller.playSeries(card.id)
        } else {
            controller.play(card.id)
        }
    }

    @objc private func searchFromDock() { browseFromDock(.search) }
    @objc private func favouritesFromDock() { browseFromDock(.favorites) }

    private func browseFromDock(_ command: AppCommand) {
        guard let controller = dockController, controller.accepts(command) else { return }
        bringWindowForward()
        controller.perform(command)
    }

    func openDownloads() {
        bringWindowForward()
        dockController?.perform(.downloads)
    }

    private func bringWindowForward() {
        NSApp.activate()
        if dockWindow?.isMiniaturized == true { dockWindow?.deminiaturize(nil) }
        dockWindow?.makeKeyAndOrderFront(nil)
    }
}

extension WebSessionController {
    var dockResumeCard: CatalogCard? {
        PlaybackDock.resumeCard(in: homeModel?.rows ?? [])
    }
}
