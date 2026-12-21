//
//  TitleThemeMusicModel+Playback.swift
//  Astrid
//

import AVFoundation
import Foundation

extension TitleThemeMusicModel {

    func ensureCapability() async -> Bool {
        if let capability {
            ThemeMusicLog.write(
                "capability cached state=\(capability.state.rawValue) allowed=\(capability.allowed) usable=\(capability.isUsable)"
            )
            return capability.isUsable
        }
        if let override = capabilityOverride {
            ThemeMusicLog.write(
                "capability override state=\(override.state.rawValue) allowed=\(override.allowed) usable=\(override.isUsable)"
            )
            capability = override
            return override.isUsable
        }
        guard let reading, let scope = await scope() else {
            ThemeMusicLog.write("capability: no reading or no profile scope → off")
            return false
        }
        ThemeMusicLog.write("capability: reading from server")
        do {
            let read = try await reading.themeSongsCapability(scope)
            if capability == nil { capability = read }
            ThemeMusicLog.write("capability read state=\(read.state.rawValue) allowed=\(read.allowed) usable=\(read.isUsable)")
            return read.isUsable
        } catch {
            // A capability read that fails leaves theme music off until the
            // shell reports a recovery; it is optional and never disrupts the
            // page.
            ThemeMusicLog.write("capability read FAILED: \(String(describing: error))")
            onCapabilityUnavailable?(nil)
            return false
        }
    }

    func load(owner: String, theme: String, pageItemID: String) {
        stopTransport()
        loadTask?.cancel()
        generation += 1
        let token = generation
        loadedOwner = owner
        loadedTheme = theme
        loadedPageItemID = pageItemID
        activeOwner = owner
        isSuspended = false
        retriesUsed = 0
        isPlaying = false
        loadTask = Task { [weak self] in
            await self?.performLoad(token: token)
        }
    }

    /// Loads the already-chosen owner/theme again with a fresh grant (a
    /// converted-theme loop or a retry after a failure).
    func reloadSame() {
        guard let owner = loadedOwner, let theme = loadedTheme, let pageItemID = loadedPageItemID else { return }
        stopTransport()
        loadTask?.cancel()
        generation += 1
        let token = generation
        loadedOwner = owner
        loadedTheme = theme
        loadedPageItemID = pageItemID
        activeOwner = owner
        isSuspended = false
        isPlaying = false
        loadTask = Task { [weak self] in
            await self?.performLoad(token: token)
        }
    }

    func performLoad(token: Int) async {
        guard let owner = loadedOwner, let theme = loadedTheme else {
            ThemeMusicLog.write("performLoad: no owner/theme (token=\(token))")
            return
        }
        guard await ensureCapability() else {
            ThemeMusicLog.write("performLoad: capability not usable → stop")
            if token == generation { stopImmediately() }
            return
        }
        guard token == generation, !Task.isCancelled else {
            ThemeMusicLog.write("performLoad: superseded after capability (token=\(token) gen=\(generation))")
            return
        }
        guard let reading, let scope = await scope() else {
            ThemeMusicLog.write("performLoad: no reading/scope → stop")
            if token == generation { stopImmediately() }
            return
        }
        do {
            ThemeMusicLog.write("grant: requesting owner=\(owner) theme=\(theme) formats=\(formats.count)")
            let grant = try await reading.themePlayback(
                ownerID: owner, themeID: theme, acceptedFormats: formats, scope
            )
            guard token == generation, !Task.isCancelled else {
                ThemeMusicLog.write("performLoad: superseded after grant (token=\(token) gen=\(generation))")
                return
            }
            guard let url = resolve(grant.url, against: scope.baseURL) else {
                ThemeMusicLog.write("grant: URL rejected (relative path malformed)")
                stopImmediately()
                return
            }
            startGrant(grant, url: url, token: token)
        } catch {
            // Themes are optional: a refused or stale grant never disrupts the
            // page.
            ThemeMusicLog.write("grant FAILED: \(String(describing: error))")
            if token == generation { stopImmediately() }
        }
    }

    /// Hands a resolved grant to the transport and starts playback unless the
    /// page was suspended while the grant was in flight.
    func startGrant(_ grant: ThemePlaybackGrant, url: URL, token: Int) {
        let source = "scheme=\(url.scheme ?? "?") host=\(url.host ?? "?") path=\(url.path)"
        ThemeMusicLog.write(
            "grant: received delivery=\(grant.delivery.rawValue) contentType=\(grant.contentType) \(source)"
        )
        isConverted = grant.delivery == .converted
        transport.onProgress = { [weak self] in self?.playbackMadeProgress(token: token) }
        transport.onEnded = { [weak self] in self?.ended(token: token) }
        transport.onFailed = { [weak self] in self?.failed(token: token) }
        transport.loop = preferences.loop && !isConverted
        ThemeMusicLog.write(
            "transport load loop=\(preferences.loop && !isConverted) converted=\(isConverted) suspended=\(isSuspended)"
        )
        transport.load(url: url)
        if isSuspended {
            // Suspended while the grant was in flight: the item stays
            // paused at the start for the same page to resume.
            ThemeMusicLog.write("performLoad: suspended while loading → staying paused")
            return
        }
        if transport.isLoaded {
            startPlayback(token: token)
        } else {
            ThemeMusicLog.write("performLoad: transport reports not loaded → not playing")
        }
    }

    /// Resolves the grant's URL — relative to the server (with any
    /// reverse-proxy path prefix), or absolute on a proxy node's origin.
    func resolve(_ raw: String, against baseURL: URL) -> URL? {
        guard let components = URLComponents(string: raw), let scheme = components.scheme, !scheme.isEmpty else {
            guard raw.hasPrefix("/") else { return nil }
            return SiloRequestURL.make(path: raw, baseURL: baseURL)
        }
        return components.url
    }

    func startPlayback(token: Int) {
        guard token == generation else { return }
        fadeTask?.cancel()
        transport.setVolume(0)
        transport.play()
        isPlaying = true
        ThemeMusicLog.write("started owner=\(loadedOwner ?? "<none>") converted=\(isConverted)")
        let ambientVolume: Float = 0.15
        fade(to: ambientVolume, token: token, completion: nil)
    }

    func resumeSuspended() {
        guard transport.isLoaded else {
            ThemeMusicLog.write("resume: item gone → reloading")
            reloadSame()
            return
        }
        if isPlaying { return }
        ThemeMusicLog.write("resume: owner=\(loadedOwner ?? "<none>")")
        startPlayback(token: generation)
    }

    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        fadeTask?.cancel()
        ThemeMusicLog.write("suspended owner=\(loadedOwner ?? "<none>") loaded=\(transport.isLoaded) playing=\(isPlaying)")
        if transport.isLoaded, isPlaying {
            transport.pause()
            isPlaying = false
        }
    }

    func ended(token: Int) {
        guard token == generation else { return }
        ThemeMusicLog.write(
            "ended converted=\(isConverted) loop=\(preferences.loop) suspended=\(isSuspended) "
                + "currentTime=\(transport.currentTime)"
        )
        // The transport loops original audio natively, so an end is reported
        // only for a converted theme (or when looping is off). A converted
        // stream cannot seek back, and its short-lived URL may have expired,
        // so a loop replays it with a fresh grant. A stream that ended without
        // playing counts against the same single retry as an error, so a
        // conversion that fails cleanly cannot replay forever.
        guard isConverted, preferences.loop, !isSuspended else { return }
        if transport.currentTime <= 0 {
            guard retriesUsed == 0 else {
                stopImmediately()
                return
            }
            retriesUsed = 1
        }
        reloadSame()
    }

    func failed(token: Int) {
        guard token == generation else { return }
        ThemeMusicLog.write(
            "audio FAILED owner=\(loadedOwner ?? "<none>") theme=\(loadedTheme ?? "<none>") retriesUsed=\(retriesUsed)"
        )
        // A failed audio URL is retried once with a fresh grant.
        guard !isSuspended, retriesUsed == 0, loadedOwner != nil, loadedTheme != nil else {
            stopImmediately()
            return
        }
        retriesUsed = 1
        ThemeMusicLog.write("retry 1 with a fresh grant")
        reloadSame()
    }

    func playbackMadeProgress(token: Int) {
        guard token == generation else { return }
        ThemeMusicLog.write("progress: playback position advancing (time=\(transport.currentTime))")
        retriesUsed = 0
    }

    /// Fades the transport volume from its current value to `target`.
    func fade(to target: Float, token: Int, completion: (@MainActor () -> Void)?) {
        fadeTask?.cancel()
        let start = transport.volume
        fadeTask = Task { [weak self] in
            for step in 1...12 {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(nanoseconds: self?.fadeStepNanos ?? 25_000_000)
                guard !Task.isCancelled, let self, token == self.generation else { return }
                let fraction = Float(step) / 12
                self.transport.setVolume(start + (target - start) * fraction)
            }
            guard let self, token == self.generation else { return }
            completion?()
        }
    }

    func stopImmediately() {
        if hasActiveItem || isPlaying || isSuspended {
            ThemeMusicLog.write(
                "stopImmediately owner=\(loadedOwner ?? "<none>") loaded=\(transport.isLoaded) "
                    + "playing=\(isPlaying) volume=\(transport.volume)"
            )
        }
        loadTask?.cancel()
        loadTask = nil
        generation += 1
        fadeTask?.cancel()
        fadeTask = nil
        isSuspended = false
        isPlaying = false
        stopTransport()
    }

    /// Stops softly: fades out, then tears the item down.
    func fadeOutAndStop() {
        guard transport.isLoaded, transport.volume > 0.01, isPlaying else {
            stopImmediately()
            return
        }
        loadTask?.cancel()
        loadTask = nil
        generation += 1
        let token = generation
        isSuspended = false
        isPlaying = false
        fade(to: 0, token: token) { [weak self] in
            self?.fadeTask = nil
            self?.stopTransport()
        }
    }

    func stopTransport() {
        transport.stop()
        transport.onProgress = nil
        transport.onEnded = nil
        transport.onFailed = nil
        loadedOwner = nil
        loadedTheme = nil
        loadedPageItemID = nil
        activeOwner = nil
        isConverted = false
    }
}
