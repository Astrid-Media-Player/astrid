<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/banners/banner-dark.webp">
    <img src="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/banners/banner-light.webp" alt="Astrid — Your Silo library on Mac." width="100%">
  </picture>
</p>

<div align="center">

[![CI](https://img.shields.io/github/actions/workflow/status/Astrid-Media-Player/astrid/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/Astrid-Media-Player/astrid/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Astrid-Media-Player/astrid?include_prereleases&sort=semver&display_name=tag&style=flat-square&label=release)](https://github.com/Astrid-Media-Player/astrid/releases)
[![macOS 15.8+](https://img.shields.io/badge/macOS-15.8%2B-000000?style=flat-square&logo=apple&logoColor=white)](#building)
[![Swift 6.4](https://img.shields.io/badge/Swift-6.4-F05138?style=flat-square&logo=swift&logoColor=white)](https://www.swift.org)
[![React](https://img.shields.io/github/package-json/dependency-version/Astrid-Media-Player/astrid/react?filename=Frontend%2Fpackage.json&style=flat-square&logo=react&logoColor=white&label=React&color=149ECA)](https://react.dev)
[![AGPL-3.0 license](https://img.shields.io/badge/license-AGPL--3.0-blue?style=flat-square)](LICENSE)

</div>

Astrid is an independent media player for [Silo Server](https://github.com/Silo-Server/silo-server/), built exclusively for macOS.

Browse films and TV shows, listen to audiobooks and pick up where you left off.

## Screenshots

Select a screenshot to open the full capture from the Silo demo.

<a href="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/sources/captures/playback.webp"><img src="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/gallery/playback.webp" alt="Big Buck Bunny paused in Astrid with the playback controls visible" width="100%"></a>

<table align="center">
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/sources/captures/show-detail.webp"><img src="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/gallery/show-detail.webp" alt="Sherlock Holmes series details, resume point and subtitles" width="100%"></a>
      <br><sub>TV show</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <a href="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/sources/captures/episode-detail.webp"><img src="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/gallery/episode-detail.webp" alt="The Case of Lady Beryl with episode playback and audio options" width="100%"></a>
      <br><sub>Episode</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/sources/captures/audiobooks.webp"><img src="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/gallery/audiobooks.webp" alt="Pride and Prejudice chapters and listening progress" width="100%"></a>
      <br><sub>Audiobooks</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <a href="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/sources/captures/subtitles.webp"><img src="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/gallery/subtitles.webp" alt="Subtitle preferences and style preview" width="100%"></a>
      <br><sub>Subtitles</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/sources/captures/connect.webp"><img src="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/gallery/connect.webp" alt="Astrid’s server address field and connection options" width="100%"></a>
      <br><sub>Connect to Silo</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <a href="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/sources/captures/sign-in.webp"><img src="https://raw.githubusercontent.com/Astrid-Media-Player/art/2f38ca333f44668c5313efe2696d3cb5cbb5b8f8/marketing/gallery/sign-in.webp" alt="Password and device code sign-in options on the public demo" width="100%"></a>
      <br><sub>Sign in to Silo</sub>
    </td>
  </tr>
</table>

[Big Buck Bunny](https://peach.blender.org/about/) © 2008 Blender Foundation / [www.bigbuckbunny.org](https://www.bigbuckbunny.org/), [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). Screenshots are cropped and scaled. The television views feature [Sherlock Holmes (1954)](https://www.fesfilms.com/public-domain/television/sh.html).

## Features

- **Finds your server** - Silo servers on your local network are listed when you connect.
- **Multiple sign-in methods supported** - sign in with the typical username/password, device code or SSO (needs to be configured on Silo first).
- **Direct play, remux and transcode** - Astrid follows Silo's chosen playback and is optimised to take advantage of your Mac's native hardware.
- **Subtitles** - browse, download and upload subtitles via Silo's connected subtitle provider, all in the player.
- **Browse and search** - explore your movie and TV libraries by genre or alphabet, open title, season and episode pages, and search across your library quickly.
- **Collections** - create manual and smart collections, share them with other profiles, sync lists from MDBList and TMDB, and browse collections on your server.
- **Favourites, watchlist and history** - keep track of what you love and plan what to watch next, and easily see what you've watched.
- **Offline downloads** - download movies, episodes, seasons or series, monitor series, and play downloaded titles offline with progress synced on reconnect.
- **Release calendar** - follow upcoming movie releases and new episodes.
- **Live TV** - browse what is on now or the full guide, and watch your server's scheduled, tuner and playlist channels.
- **Profiles and multiple servers** - save several servers, switch between profiles, create new ones and set up profile PINs.
- **Personalise your setup** - reorder your navigation, crop and upload a profile photo, and more.
- **Silo Remote** - control the title playing on your Mac from Silo's mobile app.
- **Admin tools** - admins can check server activity, scan libraries and refresh metadata, all within Astrid.

> [!WARNING]
> To use SSO, remove the official Silo app first. Both apps use the same redirect, so your Mac may send you to the wrong one after you sign in.

## Download

You can either [build Astrid yourself](#building) or download a build from [Releases](https://github.com/Astrid-Media-Player/astrid/releases), whichever you prefer!

> [!NOTE]
> The builds in Releases are ad-hoc signed rather than Developer ID signed or notarised, so macOS will warn you the first time you open one. I'm looking to sort this out soon! If you'd like to help pay for the Apple Developer Program, here's [my Ko-fi](https://ko-fi.com/lewislarsen). Absolutely no pressure to donate and thanks for giving Astrid a try! :)

<details>
<summary>How to open Astrid despite the warning</summary>

Only do this for builds downloaded from this repo's [Releases](https://github.com/Astrid-Media-Player/astrid/releases) page.

1. Move Astrid into your Applications folder, then double-click it. macOS will show a warning and won't open it yet.

   <p align="center">
     <a href="images/gatekeeper-warning.png"><img src="images/gatekeeper-warning.png" alt="macOS warning saying Astrid.app was not opened" width="300"></a>
   </p>

2. Open System Settings.
3. Click **Privacy & Security** in the sidebar, then scroll down until you see **Security**.
4. Click **Open Anyway** next to the message about Astrid.

   <p align="center">
     <a href="images/privacy-security-open-anyway.png"><img src="images/privacy-security-open-anyway.png" alt="Privacy &amp; Security settings showing the Open Anyway button next to the Astrid.app blocked message" width="520"></a>
   </p>

5. If the warning appears again, click **Open Anyway**. If prompted, enter your Mac login password and click **OK** (or use Touch ID if you prefer).

   <p align="center">
     <a href="images/open-anyway-confirmation.png"><img src="images/open-anyway-confirmation.png" alt="macOS confirmation dialog asking whether to open Astrid.app, with the Open Anyway button" width="300"></a>
   </p>

6. Astrid should now open. Your Mac will remember your exception, so you'll only need to do this once.

For more information and screenshots, see Apple's guides to [opening apps safely](https://support.apple.com/en-gb/102445) and [opening a Mac app from an unknown developer](https://support.apple.com/en-gb/guide/mac-help/mh40616/mac).

</details>

## Help

If you need help, create an issue in our repository and I'll get back to you as soon as I can.

## Building

You'll need an Apple Silicon Mac running macOS 15.8 or later and Xcode 27 or
later. From the repository root, run:

```sh
Scripts/run.sh
```

This builds and launches the Debug app. If signing fails, select a development team under
**Signing & Capabilities** for the Astrid target in Xcode.

## Technology

Astrid is written in [Swift](https://developer.apple.com/swift/), with an
interface built in React and media playback powered by
[Silo's fork of AetherEngine](https://github.com/Silo-Server/AetherEngine).

## Contributing

See [Contributing](CONTRIBUTING.md) for development setup and how pull requests are
submitted.

## AI disclosure

AI tools are used in developing this project. Each pull request has an AI involvement section listing the models used and how.

## Project ambitions

Astrid aims to keep feature parity with the official Silo offerings as much as possible. There may be exceptions where I think a feature doesn't suit Astrid and I'll make those calls individually. The goal is a great Mac experience that keeps up with the fast-paced development of Silo server.

## Relationship to Silo

Astrid uses [Silo Server's documented APIs](https://github.com/Silo-Server/silo-server)
and maintains its own [branding](https://github.com/astrid-Media-Player/art) and release cycle. Silo Media does not develop or maintain this project.

## Licence

Astrid is licensed under the [GNU Affero General Public License v3.0](LICENSE).
