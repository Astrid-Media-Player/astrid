# Performance

Audited 27 December 2026 at Astrid 0.8.1 (`8e0a9ded`). This guide records what
was measured, what changed and the budgets later work should stay inside.

All figures come from arm64 Release builds on a MacBook Pro with an M1 Pro (8
cores) and 16 GB of memory, running macOS 27.3, against the
[local Silo server](TESTING.md#local-silo-server). No other Mac was tested.

## Summary

| ID | Finding | Severity | State |
| --- | --- | --- | --- |
| PERF-01 | Every unloaded poster animated for as long as a page was open | High | Fixed |
| PERF-02 | A download report blocked the main thread for over 100 ms, up to four times a second | High | Fixed |
| PERF-03 | Every shell update rendered every card on the page again | High | Fixed |
| PERF-04 | Bridge payloads were encoded three times on the main actor | High | Fixed |
| PERF-05 | Reading free disk space blocked the main thread | Medium | Fixed |
| PERF-06 | Every page model opened its own connections | Medium | Fixed |
| PERF-07 | The playhead was sent to a page that ignores it | Low | Fixed |
| PERF-08 | Dates and digests were formatted the slow way, once per row | Low | Fixed |
| PERF-09 | A library page sends and mounts every title loaded so far | Medium | [Open](#open) |
| PERF-10 | Checking a SHA-256 media hash would block the main actor | Low | [Open](#open) |

No memory leak or retain cycle was found. Launch, artwork decoding and idle
behaviour needed no change. [What needed no change](#what-needed-no-change)
gives the evidence.

## Fixed

### PERF-01: unloaded posters animated for ever (High)

`img[data-artwork-loading]` pulsed its background colour until the image
loaded. Posters load lazily, so one off screen stays unloaded for as long as the
page is open, and WebKit repaints a colour animation on every frame wherever the
element is. Home's rows always hold some, so an idle page never rested.

A shared `IntersectionObserver` (`placeholderPulse.ts`) now marks the
placeholders in view, and only those pulse.

| Unloaded posters | WebContent CPU before | After |
| --- | --- | --- |
| 24 | 6.3% | not measured |
| 564 | 32.3% | not measured |
| 1,764 | 41.5% | 0.0% |

Measured in a separate WebKit page with the same rule, in a visible window with
nothing moving. The local server's library is too small to show it in Astrid.

### PERF-02: download reports blocked the main thread (High)

Each transfer reported twice a second, and every report rebuilt the whole
library: it walked each download's folder, made a date formatter per row and
asked macOS for free space. Two transfers doubled the rate.

Transfers now share one report every half second. A finished download is
measured once, until its row changes or the library reloads.

| Two downloads at 50 MB/s each, library of 200 | Before | After |
| --- | --- | --- |
| App CPU | 65% | 26% |
| Main thread delay, 99th percentile | 139 ms | 19 ms |
| Main thread delay, longest | 504 ms | 147 ms |
| Throughput | 88 MB/s | 97 MB/s |

### PERF-03: every card rendered on every shell update (High)

The shell holds the download state, so a report rendered it, and with it every
card on the page. New handlers and newly decoded cards defeated React's checks.

Rows and grids now render a card again only when a value it shows has changed
(`ListCard` in `PosterCard.tsx`).

| React work, production build | Before | After |
| --- | --- | --- |
| Shell update with 600 cards | 24 ms | 1.1 ms |
| Shell update with 1,800 cards | 72 ms | 1.6 ms |
| Shell update on Home, 240 cards | 8.4 ms | 0.4 ms |
| Append a page at 600 cards | 45 ms | 22 ms |
| Append a page at 1,800 cards | 114 ms | 28 ms |

Measured in jsdom, which leaves out layout and paint.

### PERF-04: bridge payloads were encoded three times (High)

A payload was encoded to JSON, decoded into a `WebJSON` tree by trying each type
in turn, then encoded again and searched twice for line separators. All of it ran
on the main actor. `WebJSONText.swift` builds the tree with
`JSONSerialization` and writes the text in one pass.

| Main actor time to send a grid | Before | After |
| --- | --- | --- |
| 60 titles | 8.4 ms | 3.2 ms |
| 600 titles | 82 ms | 24 ms |
| 3,000 titles | 412 ms | 117 ms |

### PERF-05: reading free disk space blocked the main thread (Medium)

macOS answers `volumeAvailableCapacityForImportantUsage` through another
process. It took 8 to 18 ms, and 139 ms the first time, which Time Profiler
showed as the longest stall while opening a title. Reports now show the last
amount and measure a new one off the main actor, at most every ten seconds.
Starting a transfer still asks for the exact amount.

### PERF-06: every page opened its own connections (Medium)

Each page model has a `HomeClient`, and each client had a `URLSession`. Opening
seven titles made 10 new connections, and each one repeats the TLS handshake on
an HTTPS server. Clients with the usual timeout now share one session, and the
same visit makes none. After those visits and a playback, 14 sessions were alive
instead of 29. The shared session keeps no cookies or responses.

### PERF-07: the playhead was sent to the page (Low)

`playback.state` followed the playhead and buffer, so it was sent about four
times a second. The page reads only the mode and the volume. It is now sent when
something the page shows changes. App CPU during playback went from 7.1% to 5.5%,
the mean of two runs each.

### PERF-08: slow formatting in hot paths (Low)

Making an `ISO8601DateFormatter` took 234 µs and formatting a digest with
`String(format:)` took 30 µs. `WireText.swift` does each in under 1 µs. This also
took the time to answer 120 posters from memory from 33 ms to 4 ms, because every
answer writes a timestamped diagnostic record.

## What needed no change

- **Launch**: 690 ms from starting the process to a signed-in Home, including the
  sign-in request.
- **Artwork decoding**: ImageIO decodes lazily, so checking an image takes
  0.08 ms. Moving that work off the pipeline's actor would gain nothing.
- **Idle and background**: Astrid used 0.5% CPU while idle in a visible window.
  Seasonal decorations, connection checks and the catalogue fallback pause when
  Astrid is hidden or inactive, and WebKit suspends a covered page.
- **Playback**: three minutes of 720p HEVC used 3.0% to 3.3% CPU after the
  controls hid and stayed at 70 MB, with hardware decoding, no dropped frames and
  no gap between sound and picture. Five seeks took 480 to 507 ms, and starts took
  0.7 to 1.1 s.
- **Leaks**: `leaks` found none after 28 title visits and a playback. SwiftUI keeps
  the last `PlayerModel` in its hover and menu caches until the next playback.
  The session and engine objects behind it are released.

## Open

- **PERF-09, library pages (Medium)**: native answers a grid with every title
  loaded so far, and React keeps every card mounted. The cost of a page still
  grows with how far the viewer has scrolled: 24 ms of main actor time at 600
  titles and 117 ms at 3,000. Sending only the new page needs a change to the
  bridge contract. Removing cards out of view needs a manual check of hover,
  focus, scroll restoration and the letter rail.
- **PERF-10, media hashes (Low)**: `verifyTransfer` and `repairLocalFiles` would
  hash a whole file on the main actor. Silo sends a 16-character OSHash, which
  Astrid does not check, so this code does not run today. Move it off the main
  actor before Silo sends SHA-256.
- **Download reports (Low)**: a report still carries the whole library and takes
  about 20 ms with 200 downloads, mostly reading SwiftData properties. Send only
  the changed rows if libraries grow past that.
- **Artwork cache (Low)**: the first image saved in a launch measures the cache on
  the pipeline's actor, about 115 ms for 20,000 files. Other images wait for it,
  but the interface does not.
- **Page behind the player (Low)**: the covered page still uses about 0.6% CPU
  during playback. The cause was not found.
- **Title pages (Low)**: `titleModels` keeps every title opened until the profile
  changes. Seven titles added too little to measure, so it has no limit.

## Not measured

- Intel Macs, base and later Apple silicon, external displays and macOS 15.8.
- 4K, HDR, Dolby Vision and software decoding. The local server's clips are 720p
  and five minutes long.
- Playback for longer than three minutes, and downloads over a real network.
- Layout, paint and scrolling smoothness in Astrid's own page. The project does
  not automate the interface.
- Power in watts and thermal state. `powermetrics` needs an administrator.

## Budgets

Measure a Release build on an M1 Pro or slower. Treat a result past its budget
as a regression to explain or fix.

| Measure | Now | Budget |
| --- | --- | --- |
| Launch to a signed-in Home, local server | 690 ms | 1 s |
| Main actor time to send 60 titles | 3 ms | 8 ms |
| Main actor time to send 600 titles | 24 ms | 40 ms |
| Shell update with 1,800 cards, React only | 1.6 ms | 4 ms |
| Main thread delay while downloading, 99th percentile | 19 ms | 33 ms |
| App CPU, idle in a visible window | 0.5% | 1% |
| App CPU, first 30 seconds of 720p playback | 5.5% | 8% |
| App CPU, sustained 720p playback | 3.2% | 5% |
| Seek on a local server | 0.5 s | 1 s |
| `playback.state` events while playing undisturbed | 0 | 0 |
| New connections to open a title | 0 | 0 |
| Leaks after navigation and playback | 0 | 0 |

`AstridPerformanceTests` measures the 600-title payload, and
`listCards.test.tsx`, `placeholderPulse.test.tsx`, `WebPlaybackStateTests` and
`DownloadFolderEntriesTests` fail if the behaviour behind the fixes is lost.

## Measuring

Build Release for this Mac with its own bundle ID, so the run cannot touch real
data, and sign it with `com.apple.security.get-task-allow` so Instruments can
attach. `xctrace` finds apps by name, which matches other checkouts too: launch
the copy yourself and use `--attach <pid>`. WebKit suspends a covered window, so
keep it in view when measuring the page.
