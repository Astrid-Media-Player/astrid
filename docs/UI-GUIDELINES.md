# Astrid UI guidelines

Design tokens live in `Frontend/src/styles/tokens.css`; screen styles in
`Frontend/src/styles/screens.css` and `base.css`. Always use the tokens and the
shared components rather than new colours, fonts or ad-hoc controls. Native
views use `AstridTokens` and `AstridFont`. If nothing here fits, follow
[Reuse and duplication](../CONTRIBUTING.md#reuse-and-duplication) before adding
a component or token. Every visible change needs approved mockups before
implementation, as described in [UI changes](../CONTRIBUTING.md#ui-changes).

## 1. Choosing the container: dialog vs sheet vs page

| You need… | Use | Why / example |
|---|---|---|
| A confirmation, a one-step prompt, a destructive check, or a very short form (1–3 fields) | **`ConfirmDialog`** or the small `.astrid-dialog` card | Fast, focused, low-commitment. Examples: "Sign out?", "Delete collection?", "New profile". |
| A multi-field, multi-section **create / edit flow** (grouped fields, side sections, unsaved-changes state, footer Save bar) | **Sheet** — `.astrid-settings-overlay` + `.astrid-settings` (`CollectionSheet`, `MetadataEditDialog`, `SettingsOverlay`) | Has room, groups and stays calm. Examples: Edit Metadata, Settings, New collection, Collection editor. |
| Browsing content that belongs to navigation (lists, grids, detail pages) | **Page** (`.astrid-page--scroll` inside the shell) | Scrollable main content with the sidebar/toolbar around it. Examples: Home, Library, Collections wall, Title detail. |

**Do not** put a big form flow in the small dialog card. The dialog is great for
"confirm this" or "pick one thing", not for a form with many groups — that is
what the sheet is for.

### 1.1 Dialog rules (`astrid-dialog-backdrop` / `astrid-dialog`, `ConfirmDialog`)

- Small, focused, single purpose. A title, short body, and 1–2 buttons
  (`Cancel` left, primary/destructive right).
- **Escape** and clicking the backdrop cancel — but only while the dialog is
  untouched (`!busy`); preserve unsaved input.
- Use `ConfirmDialog` for destructive actions (`destructive` styles the confirm
  button) — do not hand-roll a confirmation.
- `ConfirmDialog` leaves before it runs `onConfirm`. Clear the state that shows
  it there, and report a failure on the page behind it.
- Every dialog and sheet opens and closes through `useDialogTransition`. Wrap a
  dialog that its parent may remove, such as after a save, in `DialogPresence`
  so that it fades out before it unmounts. Under Reduce Motion it only fades.

### 1.2 Sheet rules (Settings / Edit Metadata / Collections)

The Settings sidebar lists each topic once, followed by Profile, Account and Server.
Within a topic, separate On this Mac controls from Silo Profile preferences.
Search groups individual matches by scope and opens the corresponding topic.
Use the current profile avatar and connected server name when available.
Search expands matching groups. Arrow keys preview results, Enter reveals the
control in its section, and Escape in the search field clears the query.
Keep controls with selectable scope in one location when the scope changes.
In Appearance, show device overrides under Saved by Silo. Remember only section identifiers and collapsed groups
for sidebar navigation. Offline, restore a topic with Mac controls or open Appearance.

Structure (all three sheets share it, so new sheets should too):

```text
.astrid-settings-overlay  (fixed backdrop, blurred, fade/scale-in; class `astrid-collection-overlay` for collections)
└── .astrid-settings .astrid-<name>-sheet
    ├── .astrid-settings__close   (top-right X)
    ├── .astrid-settings__sidebar (heading block + `.astrid-settings__nav` with sliding `.astrid-settings__pill`)
    └── .astrid-settings__content
        ├── inner scroll column (`astrid-settings__content-inner` / `astrid-collection-content__layout`)
        │   ├── header: `SheetHeader` (title, optional description and actions)
        │   ├── body: grouped fieldsets or rows
        │   └── footer: `CollectionSheetFooter` / `.astrid-metadata-dialog__footer`
```

- **Sidebar navigation**: one row per section, icon + label, with the sliding
  selection pill (`CollectionSheetNav` / the metadata & settings nav). Use this
  instead of horizontal tabs when the sections are peers of a long form.
- **Content header**: a section title (`.astrid-settings__section-title`) and
  one-line description (`.astrid-settings__section-desc`). The sidebar heading
  names the thing being edited ("Collection" + its name, "Edit Metadata" + the
  item).
- **Grouped fields**: `fieldset` + `legend` (`CollectionFieldGroup`), with a
  two-column responsive field grid (`astrid-collection-form__grid`) and a
  full-width `CollectionField full` for long text or complex editors. This is
  the Edit Metadata form's pattern — use it for any multi-field section.
- **Footer save bar**: `Discard` (subtle) · unsaved-changes summary · `Close` ·
  `Save` (primary, disabled while clean) · destructive action. The summary
  (`astrid-metadata-dialog__summary`) says "No changes" or "N unsaved changes".
  Read-only sheets show just `Close`.
- **Backdrop clicks never dismiss a sheet with a form.** Every way out of a
  form with unsaved changes asks first through `DiscardChangesDialog`. Pass
  `dirty` to `CollectionSheet` and close from its footer with the
  `requestClose` it hands you. Sheets are portaled to `document.body` via
  `createPortal`.

## 2. Form controls

| Element | Use it for | Avoid it for | Component / class |
|---|---|---|---|
| **Switch row** | A boolean option inside a form or settings list: title + short detail on the left, macOS-style toggle on the right. Rows sit flat on their surface with a hairline between them, never in a box. This is Astrid's checkbox — **prefer switches over checkboxes** for on/off settings ("Show to other profiles", "Show in the library's Collections tab" under Visibility, every Settings row). | A list of mutually exclusive values | `SwitchRow` (+ `Switch`); `.astrid-switch-row` |
| **Checkbox** | A secondary boolean choice or acknowledgement beside a row or inside a form. Use Astrid's brand-accented checkbox, never a browser-default control. | Primary on/off settings (use a Switch) or a list of mutually exclusive values | `Checkbox` (`.astrid-checkbox`) |
| **Segmented control** | 2–4 mutually exclusive options that should all be visible at once and change as you click (Show only → Watched / Media, chart media Movies / TV, time window Today / This week, synced source MDBList / TMDB chart / TMDB list). | Long lists, dynamic lists, more than ~4 options | `SegmentedControl` (`.astrid-segmented__option`, `aria-pressed`) |
| **Select** | Choosing from a longer or dynamic list (sort field, schedule cadence, TMDB chart names, any list the server defines). Native form control with the Astrid popup menu and `.astrid-select` chevron. | 2–4 fixed options — the segmented control reads and clicks better | `Select` from `components/forms/Input.tsx` |
| **Searchable dropdown** | A longer or dynamic list where typing to filter helps (languages, providers, large catalogues). Opens a searchable popup with a clear-`x` button. | Short fixed lists, or a plain action menu (`Dropdown`) | `SearchableSelect` from `components/forms/SearchableSelect.tsx` |
| **Input / TextArea** | Single-line values (name, link, numeric limit) / multi-line text (description). Pass `error` for a refused value (§2.3); never leave one without saying why. | — | `Input`, `TextArea` |
| **Search field** | Filtering a list or picking something from a catalogue (library search, add titles, synced-list search). Debounce remote searches (~250–300 ms); filter local lists instantly. | The toolbar's quick search, which is `SearchField` | `SearchInput` (`size="sm"` in a sidebar, popup or panel header) |
| **Page filters** | Anything that narrows, orders or lays out a page's list. See [Filtering a page](#23-filtering-a-page). | Values inside a form | `FilterToolbar`, `SortSelect` |
| **Filter chips** | Values that toggle on or off inside a sheet or editor: rule libraries, artwork providers. | Filtering a page, or form values with 2–4 fixed options | `FilterChip` (`size="sm"` in a dense toolbar) |
| **Buttons** | `data-variant="primary"` — the one main action per view (Create, Save, Play); default — secondary; `data-variant="subtle"` — quiet actions (Discard, Cancel in a sheet); `data-variant="destructive"` — destructive actions (Delete). Sizes `sm` in toolbars/footers, `md` in forms, `lg` rarely. Icon-only buttons need an `aria-label` and a tooltip (§2.2). | — | `button.astrid-button` or `Button` |

**Aligned field rows**: when two labelled fields sit side by side, put them in
`.astrid-form__row.astrid-form__row--fields` (top-aligned, equal width) so labels
sit on one baseline and controls line up even when one field has a hint below
it. Do not centre-align fields of different heights.

**Controls on sheets**: `.astrid-settings-overlay` sets the `--surface-*` tokens
for the darker sheet, and shared components pick them up. Do not write
`.astrid-…-overlay .astrid-button` rules. Text and lines keep the page's tokens
so that High Contrast reaches sheets.

### 2.1 Iconography

Icons come only from `<Icon name="…" />` (`Frontend/src/components/common/Icon.tsx`,
Phosphor, MIT). Never import a Phosphor glyph in a screen, and never add a new
name outside the semantic `IconName` union. Do not use another icon family or
Unicode/emoji icons. The licence notice is in `Frontend/THIRD_PARTY_NOTICES`.

- **Outlined by default.** Leave the weight alone (`regular`): that is the
  app's icon style. `weight="fill"` exists for the few toggled glyphs only —
  the Play triangle (`play`), the native player's play/pause/stop transport
  controls, the favourite heart when on, and the watched
  `checkCircle`. **Do not use `weight="bold"` (or other weights)** — it is not
  part of the app's icon language (the avatar picker originally shipped a bold
  check badge and it read as a different icon set).
- **No icon chips or badge disks.** Do not put a glyph inside a coloured
  circle/plate to decorate a section or dialog header. Dialog icons are plain
  outlined glyphs in `--text-secondary` (like `ConfirmDialog`'s `.astrid-confirm__icon`),
  and list/row icons sit inline at the text colour.
- **Selection is shown by accent, not by a glyph badge.** Selected presets,
  metadata image cells, chips, tabs and segmented options use an accent border
  + soft ring/tinted background (`[data-selected]` / `[aria-pressed="true"]` /
  `[aria-selected="true"]`). A check mark is reserved for inline menu rows
  (`Dropdown`) and the episode-watched state; do not float a check badge over
  a thumbnail or avatar preset. The one exception is selecting several titles,
  where a square in the poster's top-left corner is the checkbox. It appears on
  hover, on keyboard focus and in selection mode.
- **Sizes match their neighbour.** Icon-only buttons use `.astrid-icon-button`
  (26 px, transparent, `--text-tertiary`) with an `aria-label` and tooltip; a
  `Button` passes its `icon` prop at 16 px for `sm`, 18 px for `md`, 20 px for
  `lg`. Inline glyphs next to text are 13–16 px.
- **One fill per glyph.** Icons use `currentColor` so they follow the text
  colour; never hard-code a fill colour on an icon.

### 2.2 Button icons

Apply these rules to React and native SwiftUI buttons, including player
controls. Start with a clear verb. Choose by context in this order.
Primary, subtle and destructive styling do not determine icon use.

| Context | Treatment |
|---|---|
| Form, sheet, popover or confirmation footer | Text only, including Create, Save, Refresh, Delete, Resume and Cancel. Keep any dialog illustration separate. |
| Labelled Add or New action, account or device management, ordinary form action | Text only. Examples include Add title, New collection, Rename, Revoke, Reset and Try again. |
| Familiar action where the shape speeds recognition | One **leading** icon, then text. Examples include Play, Download, Upload, Crop, Search, Sync and favourite or watched toggles. Use the same symbol for the same action across screens. |
| Disclosure, direction or external destination | Place the indicator **after** the label. Keep a split button’s menu trigger separate on the trailing edge. |
| Familiar compact control | An icon alone works for transport, toolbar and card shortcuts, collapsed navigation, zoom, row controls, clear and close. Keep a visible label for unfamiliar actions and consequential confirmations. |

Sidebar destinations and menu rows can use a consistent leading symbol to
identify the destination or command. A trailing external-link indicator
can accompany a menu destination. Work in progress on a sidebar row, such as
downloads or a library being scanned or updated, always shows the trailing
`CircularProgress` ring, which uses `Spinner` when the amount is unknown. Artwork, provider logos and temporary
progress spinners convey content or state and stay separate from action icons.

Use `Button icon` for a leading glyph or place an inline `Icon` in reading
order. Keep decorative glyphs hidden from accessibility. For icon-only
controls, provide both an accessible name and one tooltip. The shared
icon-only `Button` uses its `aria-label` for the tooltip. For other controls,
use `aria-label` with `Tooltip` or a component that wraps it. Avoid
native HTML `title` tooltips. In SwiftUI use `.accessibilityLabel`
and `.help`. Update both when the action changes (Play/Pause, Pin/Unpin).

When reviewing a button, check its peers, compact and expanded layouts,
and both toggle states. Verify that the label still describes the action
without the icon and that no tooltip repeats another.

### Loading indicators

Use React `Spinner` or SwiftUI `LoadingSpinner` for an unknown wait. Use
`inline` for controls and rows, `section` for panels and `page` for whole
windows and the player. The diameters are 14, 20 and 28 with strokes of
1.75, 2 and 2.5 respectively. Centre the open arc in its slot, inherit the
foreground colour and leave the background bare.

Show the arc after 200 ms (500 ms for playback stalls). It turns once per
second or stays still with Reduce Motion. Set `Button.busyLabel` while a
command runs so its idle content reserves the same space. Give the wait one
accessible name. Keep skeletons and measured progress where available and
avoid a second indicator for the same work.

### 2.3 Filtering a page

Every page that filters, sorts or switches the layout of a list uses
`FilterToolbar`, directly under the page title or the section it affects. Do
not place a `Select` or chips above a list by hand. The toolbar gives every
control one height (`--control-height`) and moves groups to a second line
whole when the window is narrow.

| Part | Goes in | Looks |
|---|---|---|
| View or scope with a few fixed choices | `leading` (`SegmentedControl` or `Tabs`) | A track with the choice raised |
| Filters people reach for | `filters` | A filled button, blue while on |
| The rest | `moreFilters` | Together behind "Filters", with a count |
| Order | `SortSelect` as a child | Plain text with an icon, never blue |
| Search, layout and actions | Children, after the order | Their usual controls |

- Describe each filter as a `FilterField`. The button, the list, the "any"
  choice, the chip and the search field in a long list all come from it.
- The button names the filter and the chip underneath names its value. A
  segmented choice has no chip because it is already on show.
- Pass `onClear`, and `onResetMore` with `moreFilters`, as one change of state.
  Clearing fields one after another would overwrite each other's change.
- An empty list says that filters are on and offers to clear them.
- Changing a filter keeps the old titles until the new ones arrive. Wrap them in
  `.astrid-results`, set `data-stale` and `inert`, and pass `busy`. A library does this.
- Popups hang from `Popup`, which owns their position, dismissal and animation.

### 2.4 Input errors

One pattern covers every form.

- **A field's error** goes directly beneath it: `error` on `Input` and
  `TextArea`, or `FieldError` with `invalidProps` around a custom row. The
  border turns red, and an icon and message appear. The message is announced
  and read with the field.
- **A form's error** goes in a `Notice` or an authentication screen alert near the action. Use it for a lost
  connection, a server fault, a rate limit, or a refusal that names no field.
- **Swift decides** the message and which fields it belongs to. Read them with
  `stateFailure` or `commandFailure`, then place them with `fieldMessage` and
  `formMessage`. Never match on the message text.
- **Timing**: judge a value on submit, or when a required field is left empty
  (`useRequiredField`). Never judge a first value while it is being typed.
  Clear the error when the viewer edits the field it names.
- **Values**: keep what was entered. Select a refused password so typing replaces it.
  Clear a rejected unlock PIN.
- **Wording**: say what is wrong and what to do, in one or two short sentences.
  Name a cause only when the server did. Silo does not say whether the username
  or the password was wrong, so neither does Astrid.

## 3. Content elements

| Element | Use it for | Component / class |
|---|---|---|
| **Poster card** | Titles in grids/rows (posters 2:3). Right-click context menu carries the card actions. | `PosterCard`, `PosterGrid`, `PosterRow` |
| **Metadata link** | A genre or year that opens its library filtered by that value. It keeps the surrounding type, with a faint underline. Use `YearLink` for years, which stays plain text when there is nothing to open. | `MetadataLink`, `YearLink` |
| **Facts line** | A title's rating pill, year and genres. More than two genres fold behind "and more". | `ContentRatingBadge`, `GenreList`, `.astrid-detail__facts` |
| **Changing artwork** | A picture that is replaced while on screen fades into the next, never swaps. | `CrossfadeArtwork` |
| **Play disc** | The blue disc that appears in the middle of a thumbnail on hover or keyboard focus when it can play. Every card uses this one. | `PlayDisc`, `.astrid-play-disc` |
| **Selecting several titles** | A **Select** button in the toolbar of any page with a grid or list of titles. Selecting puts `SelectionBar` over that toolbar, so nothing below moves. Pages of catalogue titles use `useTitleSelection`, which also supplies the actions. Any other list uses `useSelection` with its own actions. | `useSelection`, `useTitleSelection`, `SelectButton`, `SelectionBar`, `SelectionSlot` |
| **Channel** | A TV channel: its logo, or its initials on the colour the server names, then its name and number ("Ch 1"). An On Now card and the programme dialog name the channel on the picture (`ChannelChip`, or its logo when the viewer chose that in Settings → Live TV → On this Mac) and keep the text below for the programme: title and time left, then episode or genre, then times. Native views use `PlayerChannelBadge`. | `ChannelLogo`, `ChannelName`, `ChannelChip`, `LiveTVCard`, `ProgramDialog` |
| **Collection card** | A collection poster + name + count (Collections wall, Library Collections tab, Home collections row). | `.astrid-collection-card` |
| **Header / toolbar actions** | Page-level actions belong to the page header, and actions on its list to the `FilterToolbar`; a tab's action belongs to the tab panel. Do not show a create button twice — an empty view offers its one action from the empty state (`StateView action`), and the header/toolbar button is hidden until there is content. | page header, `.astrid-library__collections-toolbar` |
| **Filter pills / tabs** | Peer views of one page (library tabs, Collections wall All / Mine / Shared / Server). They look like the segmented control but switch what is on screen; to set a value inside a form use the segmented control (§2). | `Tabs` |
| **Rules editor** | Building a rule sentence for smart collections (groups of field / operator / value with all/any, libraries, media scope). Vocabulary comes from `collections.schema` — never hard-code the server's fields. | `SmartRulesEditor` |
| **Facts list** | Read-only key/value facts (sync status: source, last sync, next sync). | `.astrid-collection-detail__facts` (`dl`) |
| **Section heading** | The title of a section or row on a page. All of them share one style. | `.astrid-row__title`, `.astrid-detail__section-title` |
| **Notice / banner** | Inline problem or status inside a page, sheet or dialog. Tone is `error`, `warning` or `success`. | `Notice` |
| **Toast** | Transient outcome of an action. Never the only copy of an error the viewer must act on in a form. See [Toasts](#toasts). | `showToast`, `toastMessages` |
| **StateView** | Full empty / error / unavailable state: one glyph, a short title, a sentence and at most one primary action (e.g. Retry, or "New collection"). | `StateView` from `components/common` |
| **Skeleton** | Loading placeholder that mirrors the loaded layout's geometry (grid cards, rows), shown only after a short delay so fast answers never flash. | `Skeleton`, `PageSkeletons`, `CollectionsSkeleton` |
| **Menu / context menu** | Secondary actions on an item (collection card ⋯ menu: open, sync, share, delete; right-click on poster cards). Arrow keys walk every menu and Escape returns focus. | `ContextMenu`, `.astrid-menu`, `.astrid-account-menu__item` |
| **Popover** | A small panel under a button, such as server or download activity. `usePopover` handles outside presses, Escape and focus. | `usePopover`, `.astrid-activity-popover` |
| **Empty states** | Say what the view is for and offer the single next step. Never a dead end. | `StateView` |

## 4. Copy and interaction conventions

- Wrap English interface text in `t("Cancel")` or `L10n.string("Cancel")`,
  including tooltips and accessibility labels. Use named placeholders for
  variable content. Follow the [interface text workflow](../CONTRIBUTING.md#interface-translations).
- A list that changes because the server did keeps the viewer's place. New
  cards pop in, the others glide with `transform`, and nothing on screen is
  replaced by a skeleton. Pass `CommandState.liveRevision` to `PosterGrid` and
  `PosterRow`, or wrap the items in `LiveItems`.
- Show the reason native sent, through `errorMessage(error, fallback)`. A bridge
  error is a plain object, so `instanceof Error` misses it. The fallback names
  what failed. Keep status codes, headers and API terms out of the interface.
- Name films and shows after the profile's libraries, on every screen. React
  reads them with `useLibraryTerms` and `kindName` (`src/libraryTerms.ts`) and
  Swift with `LibraryTerminology` or `SearchScopeTitles`. Without a library
  they fall back to movie and series.
- Use one name for each thing: **Favourites** and **Watchlist** are places and
  take capitals, **Mark as watched** is the action, new episodes **download
  automatically**, and the **admin panel** is Silo's web page while the
  **server admin** is a person.
- Confirm destructive actions with `ConfirmDialog`; the confirm label is a verb
  ("Delete", "Stop sharing"), not "OK".
- Filters that the account has nothing for fall back to a valid default (e.g.
  the Collections wall's "Shared" filter falls back to "All").
- Disabled buttons explain themselves through a hint or summary line rather
  than doing nothing silently (e.g. "Add at least one complete rule before
  saving", "Enter the list's link").
- Follow macOS display settings. Increase Contrast turns on the same
  `data-contrast="high"` tokens as the profile's High Contrast setting, and
  brightens `AstridTokens`. Reduce Transparency sets
  `data-transparency="reduced"`; give a blurred or see-through layer a solid
  background there.
- Use the motion tokens: `--motion-fast` for feedback and fades, `--motion` for
  movement. Every control answers a press: flat ones with `--pressed-wash`, raised
  ones with a small scale. The element that detects a hover must not move away
  from the pointer.
- Under Reduce Motion nothing travels, scales or turns, and fades stay at 120 ms or
  less. Never turn off `animation` on `*`, because the spinner's delay is one.
- Show a choice at once and save it behind, with `useOptimisticFlags`.
  Wait 200 ms before showing a wait, with `useSlowWait`.
- Use `aria-label`s on icon-only buttons, `role="tablist"`/`aria-selected` for
  tabs, `role="switch"` for switches, `aria-pressed` for segmented options.

### Toasts

Call `showToast` for outcomes that belong to the window. Swift’s
`WebNotificationQueue` chooses up to two visible notices and supplies their
durations through `notifications.update`. The root `ToastHost` handles motion,
hover, keyboard focus and VoiceOver. Keep screen-specific timers out of views.

- Name the affected item in curly quotes, for example *Added “Heat” to your
  watchlist.* Use “S1 E2 · Title” for an episode and “Show · Season 2” for a
  season. Give counts for batches.
- Start failures with “Could not” and name the action and item. Put the
  viewer-facing reason in `detail` when available. Offer a retry only when
  the operation is safe to repeat.
- Use `progress` for a monitored job. Use the same `operation` for its result
  so it replaces the spinner. Confirm success only after native confirmation.
- Success lasts four seconds, information five and warnings eight. Errors,
  actions and ongoing jobs wait for dismissal or a result. A repeated event
  keeps its identity so VoiceOver does not read it again.
- Use `Notice` for problems the viewer can resolve in the open dialog. Avoid
  repeating them in a toast. Connection banners follow native connectivity.
- Keep player feedback above transport controls. Download notifications on
  macOS are opt-in, grouped and anonymous, and only sent while inactive.

### 4.1 Keyboard and VoiceOver

The shared components carry these rules. Follow them when you add one.

- **Names.** Name the thing as well as the action where a page repeats it
  ("Play Heat"), or put the buttons in a `role="group"` named after it
  (`SettingsRow actionsLabel`). A label that changes with its state says it all,
  so do not add `aria-pressed` to it. State drawn on artwork, such as watched or
  progress, also goes in the control's description.
- **Explanations.** A row that explains a control wraps it in
  `FieldDescriptionContext`, as `SettingsRow` and `SwitchRow` do.
- **Headings.** The page title is an `h1`, its sections `h2`, and their parts
  `h3`. A dialog starts at `h2`.
- **Focus.** Every dialog and popover uses `useFocusTrap`, which moves focus in
  and hands it back. `useFocusRestoration` does the same for pages. Do not
  write either by hand. A control that turns off while it saves uses
  `useHeldDisabled`, so that it keeps focus.
- **Menus and tabs.** A menu is one tab stop with `moveMenuFocus`, and a tab
  strip is one with `Tabs`. ⌃↩ opens a `ContextMenu` on the focused control.
- **Popups over a dialog.** VoiceOver sees only the frontmost `aria-modal`
  element. A popup drawn in a portal needs focus and `aria-modal` of its own.
- **Contrast.** Text meets 4.5:1 and marks 3:1 on every surface token. Use
  `--accent-text` for words in the accent colour, never `--accent`.
- **Targets.** A control smaller than 24px gets its hit area from the shared
  pointer target rule in `screens.css`.
- **Player.** Dialogs use `dialogKeyboard` and their buttons `dialogControl`. Say
  what appears by itself with `announces`.

## 5. Seasonal decorations

`Season.all` in Swift owns the dates. The app snapshot carries the active
season, the saved setting and whether the player allows the layer to be drawn.
The connection and sign-in screens share an icon-led switch while a season
is active. It writes the same Mac-local preference as Settings.

- The layer sits below the whole interface at `z-index: -1`. Only `html`
  paints `--bg`. A background on `body` or a page surface hides the layer.
- Animate only `transform` and `opacity`, keep particles faint enough to read
  text over, and give every decoration a resting position for Reduce Motion.
- Never draw one while the player is on screen, including Picture in Picture.

## 6. Silo Wrapped

`features/wrapped/` is the one place that leaves the interface palette. The
recap covers the whole window and plays a scene at a time, each in a bright
tone from `wrapped.css`. Do not use those colours elsewhere.

- Build scenes from the report's own posters. Leave a scene out when the server
  sent no data for it.
- Give each tone an ink that is readable on it.
- Move things with `transform` and `opacity`. Never flash or strobe, and never
  play sound.
- Under Reduce Motion nothing moves and the viewer steps through by hand.
