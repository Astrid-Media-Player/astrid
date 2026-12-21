<p align="center">
  <picture>
    <source
      media="(prefers-color-scheme: dark)"
      srcset="https://raw.githubusercontent.com/Astrid-Media-Player/art/main/logo%20%28white%29/astrid-logo-white.svg"
    />
    <source
      media="(prefers-color-scheme: light)"
      srcset="https://raw.githubusercontent.com/Astrid-Media-Player/art/main/logo%20%28dark%29/astrid-logo-dark.svg"
    />
    <img
      src="https://raw.githubusercontent.com/Astrid-Media-Player/art/main/logo%20%28dark%29/astrid-logo-dark.svg"
      alt="Astrid Media Player"
      width="280"
    />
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

Inspired by Plex's media player but with a modern aesthetic, Astrid brings your Silo movie and television libraries to the Mac while keeping the familiar experience you're used to.

> [!NOTE]
> Astrid is in active development and doesn't have a downloadable release yet.
> For now, you'll need to build it yourself with Xcode.

## Screenshots

Click any screenshot to open it full size.

<table>
  <tr>
    <td width="50%" align="center">
      <a href="images/home.png"><img src="images/home.png" alt="Astrid home screen" width="100%"></a>
      <br><sub>Home</sub>
    </td>
    <td width="50%" align="center">
      <a href="images/player.png"><img src="images/player.png" alt="Astrid video player" width="100%"></a>
      <br><sub>Player</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <a href="images/show-detail.png"><img src="images/show-detail.png" alt="TV show details" width="100%"></a>
      <br><sub>TV show</sub>
    </td>
    <td width="50%" align="center">
      <a href="images/episode-detail.png"><img src="images/episode-detail.png" alt="Episode details" width="100%"></a>
      <br><sub>Episode</sub>
    </td>
  </tr>
</table>

<p align="center">
  <a href="images/sign-in.png"><img src="images/sign-in.png" alt="Astrid sign-in screen" width="49%"></a>
  <br><sub>Sign in</sub>
</p>

## Features

- Browse and search your movie and TV libraries.
- Pick up where you left off with Continue Watching.
- Follow upcoming releases in a calendar.
- Easily switch profiles and servers.
- Browse and grab subtitles in the player.
- Has support for Silo's 'Remote Control' feature.

## Building

You'll need an Apple Silicon Mac running macOS 15.8 or later, Xcode 27 or later
and access to a Silo Server. From the repository root, run:

```sh
Scripts/run.sh
```

This builds and launches the Debug app. If signing fails, select a development
team under **Signing & Capabilities** for the Astrid target in Xcode.

## Technology

Astrid is written in [Swift](https://developer.apple.com/swift/), with an
interface built in React and media playback powered by
[Silo's fork of AetherEngine](https://github.com/Silo-Server/AetherEngine).

## Contributing

See [Contributing](CONTRIBUTING.md) for development setup and how changes are
submitted.

## Relationship to Silo

Astrid uses [Silo Server's documented APIs](https://github.com/Silo-Server/silo-server)
and maintains its own branding and release cycle. Silo Media does not develop,
maintain, endorse or distribute Astrid.

## Licence

Astrid is licensed under the [GNU Affero General Public License v3.0](LICENSE).
