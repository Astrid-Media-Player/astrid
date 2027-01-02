# Interaction and motion audit

Audited 2 January 2027 at `3a2f53fd` (after 0.16.0). The findings describe that
commit. The State column records what has been fixed since.

Astrid's motion foundations are sound: one easing curve, short durations, and
dialogs, tabs and disclosures that reverse cleanly. The remaining roughness
comes mostly from layout that moves after it is visible, feedback that appears
too early or not at all, and shared rules applied to one component but not its
peers.

Visible fixes still need approved mockups under
[UI changes](../CONTRIBUTING.md#ui-changes).

## Summary

**Systemic** means the cause is in a shared component or rule.

| ID | Finding | Severity | Scope | Evidence | State |
| --- | --- | --- | --- | --- | --- |
| MI-01 | Title page buttons jump twice after the page is visible | High | Isolated | Measured | Fixed |
| MI-02 | Posters flicker when the pointer rests on their bottom edge | High | Systemic | Measured | Fixed |
| MI-03 | Settings switches ignore a quick reversal | High | Systemic | Measured | Fixed |
| MI-04 | Connect and Sign in flash a Cancel button that a double-click presses | High | Isolated | Measured | Fixed |
| MI-05 | With Reduce Motion, spinners overlap button labels in every sheet | High | Systemic | Measured, emulated setting | Fixed |
| MI-06 | Tooltips cover menus and appear after clicks and Escape | Medium | Systemic | Measured | Triggers fixed. Fade and shared delay open |
| MI-07 | Loading states flash, and Calendar says it is empty before it has loaded | Medium | Systemic | Measured | Fixed. No minimum time, as it would hold back loaded content |
| MI-08 | Submenus close when the pointer moves diagonally towards them | Medium | Systemic | Measured | Fixed |
| MI-09 | The mini to full player animation never runs | Medium | Isolated | Measured, cause reproduced | Fixed |
| MI-10 | Native overlays declare fades that never play | Medium | Systemic | Part measured, part reproduced | Declared fades fixed. New ones need approval |
| MI-11 | Changing a filter blanks the grid and moves it 38px | Medium | Systemic | Measured | Fixed in libraries |
| MI-12 | Most controls have no pressed state | Medium | Systemic | Code, part measured | Open |
| MI-13 | Watchlist gives no feedback until the server answers | Medium | Isolated | Measured | Fixed |
| MI-14 | Reduce Motion has several conflicting policies | Medium | Systemic | Code, part measured | Sheets, sidebar and chevron fixed. Policy needs approval |
| MI-15 | Player controls vanish from under a resting pointer | Medium | Isolated | Measured, documented design | Fixed |
| MI-16 | Menus highlight two rows at once | Low | Systemic | Measured | Fixed |
| MI-17 | Menus grow from the wrong corner | Low | Systemic | Measured | Fixed |
| MI-18 | The sidebar highlight trails the sidebar | Low | Isolated | Measured | Sidebar fixed. Settings pace needs approval |
| MI-19 | Older toasts jump when another arrives | Low | Systemic | Measured | Open |
| MI-20 | Quick search collapses before it fades | Low | Isolated | Measured | Fixed |
| MI-21 | Busy and disabled styling flickers and varies | Low | Systemic | Measured | Fixed. Cursors kept, as #242 chose them |
| MI-22 | Small gaps in native control states | Low | Isolated | Code | Open |
| MI-23 | Durations and easings bypass the tokens | Low | Systemic | Code | Open |

## Previously reported defects

| Report | State now |
| --- | --- |
| Loading indicator flicker | Fixed in search (#209). The same fault remains elsewhere, see MI-07. |
| Search filter flicker | Fixed in search (#227). Library filters still blank, see MI-11. |
| Connection button flicker | Fixed for **Check connection** (#228). Connect and Sign in still flash, see MI-04. |
| Tooltip flicker | #236 removed tooltips from close buttons. The shared causes remain, see MI-06. |
| Missing accordion transitions | Fixed (#229). Rapid toggling reverses from the current height. |

The pattern matters more than the individual bugs: each fix landed on one
screen, and its rule did not move into the shared component.

## High severity

### MI-01 Title page buttons jump

- **Reproduce:** open a film that has title art on a server with about 400ms of
  latency.
- **Measured:** the Play row sits at y=240 in the skeleton, moves to 192 when
  the details arrive, then to 305 when the logo loads 415ms later. The page is
  already fully visible. Cast moves 852, 500, 602. A click aimed at Play can land
  on another control.
- **Cause:** the logo is an `img` with only maximum sizes, so it has no height
  until it loads
  ([TitleDetailScreen.tsx:1192](../Frontend/src/features/detail/TitleDetailScreen.tsx),
  `.astrid-title-logo` in [screens.css:7767](../Frontend/src/styles/screens.css)).
  The skeleton reserves a different height again.
- **Fix:** give the title a fixed block height while title art is expected, use
  the same height in the skeleton, and fade the logo in.

### MI-02 Poster hover flicker

- **Reproduce:** rest the pointer on the bottom 1.5px of any poster.
- **Measured:** 50 or 51 hover changes in 1.6 seconds, with the lift and shadow
  shaking. At 3px from the edge there is one change, as intended.
- **Cause:** the element that detects the hover is the one that moves up 2px
  ([screens.css:1200](../Frontend/src/styles/screens.css)), so it leaves the
  pointer, drops back and starts again.
- **Affected:** posters and Live TV cards. Profile tiles (line 174) and downloaded
  posters (line 9198) share the cause but were not reproduced.
- **Fix:** detect hover on a parent that stays still and move a child.
  `.astrid-collection-card` (line 5630) already does this.

### MI-03 Switches ignore a quick reversal

- **Reproduce:** with 400ms of latency, turn on a setting, then turn it off 200ms
  later.
- **Measured:** the switch stays on. Input is refused for about 830ms, the cursor
  becomes "not allowed", and nothing says the second click was lost.
- **Cause:** each write disables the control until the server answers.
  `useHeldDisabled` also discards input from a keyboard user in that time.
- **Fix:** keep the switch enabled, remember the latest choice and send it when
  the current write finishes. Revert and explain if it fails.

### MI-04 Connect and Sign in flash Cancel

- **Reproduce:** connect to an address that refuses at once, or enter a wrong
  password. Separately, double-click the left side of **Connect**.
- **Measured:** Connect shrinks from 360px to 262px to fit Cancel, then snaps
  back: one frame for a refused address and 84ms for a wrong password. On a
  double-click, the second click lands on Cancel and aborts the attempt.
- **Cause:** Cancel is inserted before the button the moment the request starts
  ([ConnectionScreen.tsx](../Frontend/src/features/connection/ConnectionScreen.tsx),
  and the same pattern in `SignInScreen.tsx`).
- **Fix:** keep the main button's position and width. Show Cancel in its own
  place after the 200ms spinner delay.

### MI-05 Reduce Motion breaks busy buttons in sheets

- **Reproduce:** turn on Reduce Motion, open Settings → Server Information and
  press **Check connection**.
- **Measured:** the spinner is drawn over the label for the whole wait, and
  appears at once instead of after 200ms.
- **Cause:** `.astrid-settings-overlay * { animation: none }`
  ([screens.css:9739](../Frontend/src/styles/screens.css)) also removes
  `astrid-reveal`, which hides the label and delays the spinner. It is a timer
  written as an animation, not motion.
- **Affected:** every `busyLabel` button in Settings, Edit Metadata, Fix Match and
  collection sheets. The rule also removes the sheet's own fade, which the
  [UI guidelines](UI-GUIDELINES.md#11-dialog-rules-astrid-dialog-backdrop--astrid-dialog-confirmdialog)
  promise to keep.
- **Fix:** delete the blanket rule and list the movements it was meant to stop.

## Medium severity

### MI-06 Tooltips

All 68 uses share [Tooltip.tsx](../Frontend/src/components/common/Tooltip.tsx),
so one change fixes every case.

| Behaviour | Measured |
| --- | --- |
| Covers an open menu | Click ⋮ on a title page and keep still. "Title options" appears over the menu it opened. |
| Appears after dismissal | Right-click a poster and press Escape. A "Play" tooltip appears on the card. The same happens after closing Server activity. |
| Stays up through a click | "Mark as watched" becomes "Mark as unwatched" and resizes while still showing. |
| Never fades | It appears and disappears in one frame. |
| Waits in full again | Moving to the next toolbar button restarts the 350ms delay, leaving a gap of about 350ms. |

- **Cause:** nothing hides it on press, any focus shows it (including focus that
  code restores), and instances share no state.
- **Fix:** hide and cancel on press. Show on focus only after Tab or arrow keys.
  Suppress it while the trigger has `aria-expanded="true"`. Share a short "warm"
  period so neighbours appear at once, and fade over `--motion-fast`.

### MI-07 Loading states

- **Calendar:** says "Nothing scheduled this month", then "Loading…", then the
  answer, every time the month changes. The empty state does not check that the
  request has settled
  ([CalendarScreen.tsx:380](../Frontend/src/features/home/CalendarScreen.tsx)).
- **Flashing skeletons:** at 400ms of latency, Shows and History draw a full
  skeleton for 255ms and 223ms. `useCommandState` waits 180ms before showing one
  but has no minimum time. Search has both.
- **No delay:** Downloads and the metadata Images tab draw skeletons at once.
- **Headings:** Shows keeps its heading while loading. History loses it.
- **Fix:** move search's delay and minimum time into `useCommandState`, keep page
  headings mounted, and draw an empty state only from settled data.

### MI-08 Submenu aim

- **Reproduce:** open ⋮ on a show, hover **Rate**, then move straight to a low
  rating.
- **Measured:** the submenu closes within 84ms, as the pointer crosses "Not
  Interested".
- **Cause:** entering any other row closes it immediately
  ([ContextMenu.tsx](../Frontend/src/components/menus/ContextMenu.tsx)).
- **Fix:** keep it open while the pointer is heading for it, or wait about 150ms
  before a sibling takes over.

### MI-09 Mini to full player

- **Reproduce:** return to the full player from the mini player.
- **Measured:** the picture changes in one frame, in two runs.
- **Cause:** `PlayerArrivalMotion` wraps an `if`/`else`
  ([InWindowPlayer.swift:28](../Astrid/Features/Playback/Presentation/InWindowPlayer.swift)).
  When the branch changes, SwiftUI rebuilds the modifier, so its trigger never
  changes. With the same source file in a small test app the animation produced
  2 updates. With the branches inside a `ZStack` it produced 41.
- **Fix:** put the branches in a stable container. Then judge the motion again,
  because nobody has seen it in the app. The unit tests cover only its numbers.
- **Related:** full to mini is an immediate cut by design.

### MI-10 Native overlays cut in and out

- **Measured:** the Playback Stats menu and panel each appear in one frame. The
  settings dialog fades properly.
- **Cause:** a `.transition` needs an animation on a parent for the value that
  adds the view. These have none:

| View | State |
| --- | --- |
| Skip Intro / Recap / Credits, buffering spinner, channel message | Declares `.transition(.opacity)`, never driven |
| Stats menu and panel, audiobook speed and timer menus, server banner | No transition |
| Playing Next under Reduce Motion | Chooses a fade, then sets its animation to `nil` |

- **Evidence:** the undriven case was reproduced in a small test app with the same
  structure, not seen in Astrid.
- **Fix:** one shared overlay modifier that owns both the transition and its
  animation.

### MI-11 Filter changes

- **Measured at 400ms:** choosing a genre empties the grid for 180ms, shows a
  skeleton for 240ms, then draws results 38px lower because the filter chips have
  been inserted above.
- **Fix:** keep the old cards, dimmed, until the answer arrives, as search now
  does. Fold the chip row open with the accordion primitive.

### MI-12 Pressed states

- **Web:** 12 of 81 hover styles have an `:active` style. A few others inherit one
  from `.astrid-button`. Navigation rows, menu items, tabs, chips, posters and the
  account button have none.
- **Native:** `PlayerIconButtonStyle` and `MiniPlayerIconStyle` animate only
  hover, so the press snaps in one frame. Play eases over about seven. Press
  scales are 0.92, 0.94 and 0.98 for similar controls.
- **Fix:** `--pressed-wash` for flat controls and one press scale for raised
  ones. Animate `isPressed` in the two native styles.

### MI-13 Watchlist feedback

- **Measured:** nothing changes for 515ms after pressing **Add to Watchlist** at
  400ms of latency.
- **Fix:** update at once and revert with a toast on failure. Check favourites and
  watched on the same page.

### MI-14 Reduce Motion policy

| Surface | Under Reduce Motion |
| --- | --- |
| Small dialogs, native dialogs, episode panel | Fade |
| Settings and other sheets | Cut, although the guidelines say fade |
| Menus, popovers, toasts, pages | Cut |
| Player loading screen, outage notice | Cut |
| Sidebar width, account chevron | Still move |

- **Fix:** adopt one rule. Remove travel, scale and rotation. Keep opacity and
  colour changes of 120ms or less. Record it in the UI guidelines.

### MI-15 Player controls auto-hide

- **Measured:** controls leave about 0.5 seconds after the pointer stops on the
  picture, and 1.5 seconds after it stops on a button. The pointer hides too.
- **Context:** this follows [Playback §17.1](PLAYBACK.md), and Settings offers
  longer times. It leaves little time to read a control's tooltip.
- **Fixed:** controls now stay for as long as the pointer is on them. The delay
  over the picture is unchanged.

## Low severity

| ID | Detail | Fix |
| --- | --- | --- |
| MI-16 | Hover one menu row, then press an arrow key: one row has a ring and another a wash. Arrows also start from the top, not the hovered row. | Keep one active row that both inputs move, as `OptionPopup` does. |
| MI-17 | `transform-origin` is always `top left`. A menu pushed up by the window edge, or opened from a right-aligned ⋮, grows away from its source. | Set the origin from the final position. |
| MI-18 | The sidebar resizes in about 150ms and its highlight in about 450ms. Labels vanish on the first frame. In Settings the highlight arrives about 350ms after the page. | Do not animate the highlight during a resize. Use `--motion` instead of `--motion-glide`. Fade labels. |
| MI-19 | The older toast jumps 56px in one frame. | Reuse the `LiveItems` movement. |
| MI-20 | On Escape the panel drops from 195px to 12px, then fades. | Keep results mounted until the fade ends. |
| MI-21 | Buttons dim to 0.7 as soon as they are busy. **Check connection** has a private rule that waits 200ms. Disabled controls mix `default` and `not-allowed` cursors. | Move that rule to `.astrid-button`. Use `default`, as macOS does. |
| MI-22 | Destructive dialog buttons and the Skip button have no hover. Setting headers and chapter rows change without easing. The volume thumb does not grow like the scrubber's. The audiobook player uses the system spinner with no delay. | Align each with its shared peer. |
| MI-23 | Beside the four motion tokens, screens use 130, 140, 150, 160, 180, 240, 600 and 650ms. Nine transitions use `ease`. Native code repeats `.easeInOut(0.12)` in over ten places. | See below. |

## Patterns to standardise

| Pattern | Rule | Owner |
| --- | --- | --- |
| Waiting | Nothing for 200ms, then visible for at least 200ms. Reserve the space first. | `useCommandState`, `Button` |
| Saving a choice | Show it at once, keep the control live, send the latest value, revert with a reason. | One hook for switches, watchlist and favourites |
| Hover lift | The element that detects hover never moves. | Card styles |
| Pressed | Wash for flat controls, one scale for raised ones. | `tokens.css`, `AstridTokens` |
| Overlays | Fade in, quicker fade out, grow from the source. | `Popup`, `ContextMenu`, `Tooltip`, one native modifier |
| Reduce Motion | No travel, short fades, never `animation: none` on `*`. | `tokens.css`, UI guidelines |
| Motion tokens | Map 130–180ms to `--motion-fast` or `--motion`. Add an exit curve and a 600ms artwork fade. Mirror them in Swift. | `tokens.css`, `AstridTokens` |

None of this needs new or longer motion. Most of it removes movement.

## Suggested order

1. **Shared feedback:** MI-13 and the rest of MI-06 and MI-07.
2. **Consistency:** MI-10, MI-12, MI-14, MI-21, MI-23.
3. **Finish:** MI-16 to MI-20, MI-22.

Regression tests suit the switch queue, tooltip triggers, minimum loading time,
Calendar's empty state and submenu timing. Hover geometry, MI-01 and MI-09 need a
manual check.

## What already works well

- Dialogs and sheets reverse from where they are when closed mid-opening.
- Tabs keep up with five rapid switches, and the indicator retargets smoothly.
- Accordions reverse from their current height.
- Quick search keeps results in place while typing, without flicker.
- Scrubbing does not snap back on release.
- Focus rings were visible at each of the 14 Tab stops checked.
- No slow frames (over 25ms) when the sidebar or Settings opened. Page changes
  reached 33ms at most, and one Settings section 46ms.

## Method

The Debug app ran as two isolated copies with their own bundle IDs, data and
Keychain entries, against the [local Silo server](TESTING.md#local-silo-server).
One copy had 400ms added to every response. A test library loaded into the
process sent events to Astrid's window and sampled layout on each frame. Window
capture at 60 frames per second measured the player. Every stylesheet and the
native presentation code were also read.

## Not verified

- **Light appearance:** Astrid is always dark, so there was nothing to compare.
- **System Reduce Motion:** the web view was tested by switching its media rules,
  and the player by overriding the value it reads. The Mac's setting was not
  changed.
- **Player hover:** the player compares against the real pointer, which was not
  moved. Native hover findings come from code.
- **Real hardware input:** trackpad, momentum scrolling and high refresh rate
  displays.
- **Read only in code:** audiobook player, subtitle browser, Playing Next, skip
  markers, Silo Wrapped, seasonal decorations, collection rules, requests and
  drag reordering.
- **Not reached:** download progress (the test server has downloads off), full
  screen, channel playback, VoiceOver, High Contrast and very large libraries.
- **Ruled out:** tooltips left behind on a button that disables itself, and a slow
  select popup seen once in four attempts.
