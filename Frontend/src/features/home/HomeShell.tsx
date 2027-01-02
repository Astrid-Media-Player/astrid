import { useOptimisticFlags } from "../../hooks/useOptimisticFlags";
import { usePopover } from "../../hooks/usePopover";
import { libraryTerms, LibraryTermsProvider } from "../../libraryTerms";
import { DialogPresence } from "../../components/common/DialogPresence";
import { ServerActionsDisabled } from "../../hooks/useServerUnavailable";
import { ProfileImage } from "../../components/media/ProfileImage";
import { Tooltip } from "../../components/common/Tooltip";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { AppearanceContext, useProfileAppearance } from "../../appearance";
import type { HomeCommand } from "../../app/AppShell";
import { Commands, Events } from "../../bridge/types";
import type {
  AppStateSnapshot,
  CardToggleResult,
  CatalogCardPayload,
  DownloadsLibraryState,
  DownloadQualityOutcomePayload,
  HomeState,
  LibraryFilterPayload,
  PersonalSupport,
  LibraryPayload,
  LibrarySortPayload,
  MetadataCapabilities,
  NavigationPayload,
  LiveTVFilter,
  LiveTVHomeRows,
  LiveTVLineup,
  LiveTVState,
  TitleChangedPayload,
  SearchScope,
  WrappedState,
} from "../../bridge/types";
import { useServerManager } from "../../app/ServerManagerContext";
import { useBridge } from "../../app/BridgeContext";
import { isActingAdmin } from "../../utils/actingAdmin";
import { analyzeBackdropImage } from "../../utils/backdropContrast";
import { installScrollbarAutoHide } from "../../utils/scrollbarAutoHide";
import { useScrollRestoration } from "../../hooks/useScrollRestoration";
import { useFocusRestoration } from "../../hooks/useFocusRestoration";
import { focusFirstMenuItem, followMenuPointer, moveMenuFocus } from "../../utils/menuFocus";
import { prefersReducedMotion } from "../../utils/reducedMotion";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useCommandState } from "../../hooks/useCommandState";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import {
  useCatalogChangeRefresh,
  useCatalogItemEvents,
  useUpdatingLibraries,
} from "../../hooks/useCatalogItemEvents";
import { usePlaybackSurfaceRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { resetItemProcessing } from "../../components/media/ItemProcessing";
import {
  resetArtworkUpdates,
  useArtworkChangedEvents,
} from "../../components/media/ArtworkUpdates";
import { AstridLogo } from "../../components/layout/AstridLogo";
import {
  Sidebar,
  type SidebarDestination,
  type SidebarGroup,
} from "../../components/layout/Sidebar";
import { useLibraryAdmin } from "../libraryAdmin/useLibraryAdmin";
import { Toolbar } from "../../components/layout/Toolbar";
import { Icon } from "../../components/common/Icon";
import {
  cardActionName,
  listChanged,
  listUnchanged,
  reasonFrom,
  withReason,
} from "../../components/common/toastMessages";
import { showToast } from "../../components/common/toasts";
import { isInContinueWatching } from "./continueWatching";
import { HomeScreen, type HomeScreenState } from "./HomeScreen";
import { LibraryScreen, type LibraryTab } from "./LibraryScreen";
import { resolveLibraryEntryTab } from "../library/defaultLibraryTab";
import {
  genreFilter,
  normalizeLibraryFilters,
  normalizeLibrarySort,
  withFilterValue,
  yearFilter,
} from "../library/filters";
import { BrowseScreen } from "./BrowseScreen";
import { SectionBrowserScreen } from "./SectionBrowserScreen";
import { HomeLayoutDialog } from "./HomeLayoutDialog";
import { InboxDialog } from "../requests/InboxDialog";
import { RequestsDialog } from "../requests/RequestsDialog";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { TitleDetailScreen } from "../detail/TitleDetailScreen";
import { ShellBackdrop } from "../detail/ShellBackdrop";
import { PersonScreen } from "../detail/PersonScreen";
import { CalendarScreen } from "./CalendarScreen";
import type { CalendarTarget } from "./calendar";
import { SearchField } from "../search/SearchField";
import { SearchScreen } from "../search/SearchScreen";
import { LiveTVScreen } from "../liveTV";
import { LiveTVSheet } from "../liveTV/LiveTVSheet";
import { DownloadsScreen } from "../downloads/DownloadsScreen";
import { DownloadActivityButton } from "../downloads/DownloadActivityButton";
import { summarizeDownloadActivity } from "../downloads/downloadActivity";
import { qualityOutcomeToast } from "../downloads/downloadFormatting";
import {
  CollectionsScreen,
  CollectionDetailScreen,
  CollectionViewScreen,
  type CollectionOpenTarget,
} from "../collections";
import { WrappedPresent, WrappedTakeover, type TakeoverOrigin } from "../wrapped";
import { useLocalDay } from "./useLocalDay";
import { SidebarEditor } from "./SidebarEditor";
import { Button } from "../../components/common/Button";
import { SettingsOverlay } from "../settings/SettingsOverlay";
import type { SettingsSection } from "../settings/settingsSections";
import { ServerActivityButton } from "../admin/ServerActivityButton";
import { MetadataEditDialog } from "../metadata/MetadataEditDialog";
import { MatchItemDialog } from "../metadata/MatchItemDialog";
import { useItemMetadataRefresh, resetItemRefreshStates } from "../metadata/useItemMetadataRefresh";
import {
  sidebarLayoutKey,
  arrangeSidebar,
  isSidebarItemListKnown,
  setSidebarHidden,
  toggleSidebarPin,
  useSidebarLayout,
  type SidebarLayoutScope,
} from "../../utils/sidebarLayout";
import {
  CardFlagsContext,
  UpdateCardFlagsContext,
  type CardFlagOverride,
  type CardFlagOverrides,
} from "../../components/media/CardFlags";
import { YearNavigationContext } from "../../components/media/YearLink";
import { invalidateSeriesCounts, resetSeriesCounts } from "../../components/media/SeriesCounts";
import { t } from "../../i18n";

type SidebarId =
  | "home"
  | "forYou"
  | "collections"
  | "watchlist"
  | "favorites"
  | "calendar"
  | "history"
  | "liveTV"
  | "downloads"
  | `library:${string}`;

export type Route =
  | {
      kind: "section";
      sidebar: SidebarId;
      tab?: LibraryTab;
      /** Active title-grid filters (library sections). */
      filters?: LibraryFilterPayload[];
      /** Active title-grid order (library sections). */
      sort?: LibrarySortPayload;
      month?: string;
      libraryID?: string;
      /** An upcoming episode to select and highlight in the calendar. */
      calendarTarget?: CalendarTarget;
      /** Which channels the Live TV page shows. */
      liveTVFilter?: LiveTVFilter;
    }
  | {
      kind: "title";
      itemID: string;
      sidebarTitle?: SidebarTitle;
      inheritedSidebar?: SidebarId;
      from?: Route;
    }
  | { kind: "person"; personID: string; name: string; inheritedSidebar?: SidebarId; from?: Route }
  | {
      kind: "search";
      query: string;
      scope?: SearchScope;
      genre?: string;
      letter?: string;
      from?: Route;
    }
  | {
      kind: "browse";
      sectionID: string;
      scope: "home" | "library";
      libraryID?: string;
      title: string;
    }
  | {
      kind: "collection";
      collectionID: string;
      source: "user" | "library";
      title: string;
      edit?: boolean;
      from?: Route;
    };

/** The pages kept apart below the libraries in the sidebar. */
function secondaryDestinations(): SidebarDestination[] {
  return [
    { id: "forYou", title: t("For You"), icon: "forYou" },
    { id: "collections", title: t("Collections"), icon: "collection" },
    { id: "watchlist", title: t("Watchlist"), icon: "watchlist" },
    { id: "favorites", title: t("Favourites"), icon: "heart" },
    { id: "calendar", title: t("Calendar"), icon: "calendar" },
    { id: "history", title: t("History"), icon: "history" },
    // Shown only while the profile has channels. It stays listed here, because
    // the saved arrangement drops what is not.
    { id: "liveTV", title: t("Live TV"), icon: "liveTV" },
    // Always offered: the page itself reports whether Silo enables downloads
    // for this profile, so the destination never disappears when they are off.
    { id: "downloads", title: t("Downloads"), icon: "download" },
  ];
}

/** The single media family a row's cards name: all films, or only series
 * (and their seasons/episodes). Undefined for an empty or mixed row. */
export function familyFromCards(
  cards: Pick<CatalogCardPayload, "kind">[],
): "movies" | "tvShows" | "audiobooks" | undefined {
  if (cards.length === 0) return undefined;
  if (cards.every((card) => card.kind === "audiobook")) return "audiobooks";
  if (cards.every((card) => card.kind === "movie")) return "movies";
  if (
    cards.every(
      (card) => card.kind === "series" || card.kind === "episode" || card.kind === "season",
    )
  ) {
    return "tvShows";
  }
  return undefined;
}

/** The sidebar destination a "See all" list belongs to: the row's resolved
 * `relatedDestination` (a library id, or `forYou` for a Home "Recommended for
 * You" row), else the library of the media family the row names, else the
 * library it was opened from. Undefined for a mixed Home row that names no
 * library (the sidebar then highlights Home). */
export function relatedLibraryID(
  location: { sectionID: string; scope: "home" | "library"; libraryID?: string },
  home: Pick<HomeState, "rows" | "libraries"> | undefined,
): string | undefined {
  if (location.scope === "library" && location.libraryID) return location.libraryID;
  const rows = home?.rows ?? [];
  const row = rows.find((candidate) => candidate.id === location.sectionID);
  if (!row) return undefined;
  if (row.relatedDestination) return row.relatedDestination;
  if (row.libraryID) return row.libraryID;
  if (
    row.sectionType === "recommended_for_you" ||
    row.titleKey === "home.section.recommendedForYou"
  )
    return "forYou";
  const family = row.mediaFamily ?? familyFromCards(row.items);
  if (!family) return undefined;
  const kind = family === "movies" ? "movies" : family === "tvShows" ? "tvShows" : "other";
  return home?.libraries.find((library) => library.kind === kind)?.id;
}

/** The media family a title detail kind belongs to for library navigation. */
function titleLibraryKind(kind: string | undefined): LibraryPayload["kind"] | undefined {
  if (kind === "audiobook") return "audiobooks";
  if (kind === "movie") return "movies";
  if (kind === "series" || kind === "season" || kind === "episode") return "tvShows";
  return undefined;
}

/** Libraries named by the pages a title was opened from, nearest first. */
function originLibraryIDs(route: Route | undefined, depth = 0): string[] {
  if (!route || depth > 50) return [];
  if (route.kind === "section") {
    if (!route.sidebar.startsWith("library:")) return [];
    const id = route.sidebar.slice("library:".length);
    return id ? [id] : [];
  }
  if (route.kind === "browse") {
    return route.scope === "library" && route.libraryID ? [route.libraryID] : [];
  }
  if (route.kind === "title" || route.kind === "person") {
    const inherited = route.inheritedSidebar?.startsWith("library:")
      ? route.inheritedSidebar.slice("library:".length)
      : undefined;
    return [...(inherited ? [inherited] : []), ...originLibraryIDs(route.from, depth + 1)];
  }
  if (route.kind === "search" || route.kind === "collection") {
    return originLibraryIDs(route.from, depth + 1);
  }
  return [];
}

/**
 * The library a genre or year click opens: the title's originating library
 * when it holds the title's media type, else the first library of that type.
 * Returns undefined when the title has no media family or the profile has no
 * matching library.
 */
export function libraryIDForTitleKind(
  route: Route,
  home: Pick<HomeState, "libraries"> | undefined,
  titleKind: string | undefined,
): string | undefined {
  const wanted = titleLibraryKind(titleKind);
  if (!wanted) return undefined;
  const libraries = home?.libraries ?? [];
  for (const id of originLibraryIDs(route)) {
    const library = libraries.find((candidate) => candidate.id === id);
    if (library?.kind === wanted) return library.id;
  }
  return libraries.find((library) => library.kind === wanted)?.id;
}

/**
 * Where a genre or year click goes: the library `libraryIDForTitleKind` names,
 * filtered by that value. On that library's own title grid it narrows the
 * filters and order already in use. Undefined when there is no such library.
 */
export function filteredLibraryRoute(
  route: Route,
  home: Pick<HomeState, "libraries"> | undefined,
  titleKind: string | undefined,
  filter: LibraryFilterPayload,
): Route | undefined {
  const libraryID = libraryIDForTitleKind(route, home, titleKind);
  if (!libraryID) return undefined;
  const sidebar: SidebarId = `library:${libraryID}`;
  if (route.kind === "section" && route.sidebar === sidebar && route.tab === "library") {
    return {
      ...route,
      filters: withFilterValue(route.filters, filter.kind, filter.value),
    };
  }
  return { kind: "section", sidebar, tab: "library", filters: [filter] };
}

/** The minimal route shape the sidebar highlight rule reads. */
export type SidebarRouteLike =
  | { kind: "section"; sidebar: SidebarId }
  | {
      kind: "browse";
      sectionID: string;
      scope: "home" | "library";
      libraryID?: string;
      title: string;
    }
  | {
      kind: "title";
      itemID: string;
      sidebarTitle?: SidebarTitle;
      inheritedSidebar?: SidebarId;
      from?: SidebarRouteLike;
    }
  | {
      kind: "person";
      personID: string;
      name: string;
      inheritedSidebar?: SidebarId;
      from?: SidebarRouteLike;
    }
  | { kind: "search"; query: string; from?: SidebarRouteLike }
  | {
      kind: "collection";
      collectionID: string;
      source: "user" | "library";
      title: string;
      from?: SidebarRouteLike;
    };

type SidebarTitle = Pick<CatalogCardPayload, "id" | "kind">;

/** Keep the section for Escape from search, and the nearest library for
 * cast and related titles. Back already owns the full trail. */
export function detailOrigin(
  route: Route,
  home: Pick<HomeState, "rows" | "libraries"> | undefined,
) {
  if (route.kind !== "title" && route.kind !== "person") return { from: route };
  return { from: route.from, inheritedSidebar: sidebarSelectionFor(route, home) ?? undefined };
}

/** Highlight the displayed title's library independently of Back history. */
export function sidebarSelectionFor(
  candidate: SidebarRouteLike | undefined,
  home: Pick<HomeState, "rows" | "libraries"> | undefined,
  title?: SidebarTitle,
): SidebarId | null {
  if (!candidate) return null;
  if (candidate.kind === "section") return candidate.sidebar;
  if (candidate.kind === "collection") return "collections";
  if (candidate.kind === "browse") {
    // "See all" keeps the row's destination highlighted: its library, the
    // For You nav item for "Recommended for You", or Home.
    const destination = relatedLibraryID(candidate, home);
    if (!destination) return "home";
    return destination === "forYou" ||
      destination === "watchlist" ||
      destination === "favorites" ||
      destination === "calendar" ||
      destination === "history" ||
      destination === "downloads"
      ? destination
      : `library:${destination}`;
  }
  if (candidate.kind === "title") {
    const origin = candidate.inheritedSidebar ?? sidebarSelectionFor(candidate.from, home);
    title ??= candidate.sidebarTitle;
    // Detail data can briefly belong to the previous route while loading.
    if (title?.id !== candidate.itemID) return origin;
    const family = familyFromCards([title]);
    if (!family) return origin;
    const matching = home?.libraries.filter((library) => library.kind === family) ?? [];
    if (matching.some((library) => origin === `library:${library.id}`)) return origin;
    return matching[0] ? `library:${matching[0].id}` : origin;
  }
  if (candidate.kind === "person")
    return candidate.inheritedSidebar ?? sidebarSelectionFor(candidate.from, home);
  return null;
}

/**
 * The value a card menu's Add to / Remove from Favourites or Watchlist press
 * asks for: the opposite of the flag the card currently shows. An in-place
 * override (a confirmed earlier press) wins over the card's own `userState`.
 */
export function nextCardFlag(
  kind: "favorite" | "watchlist",
  card: CatalogCardPayload,
  overrides: CardFlagOverrides,
): boolean {
  const current =
    kind === "favorite"
      ? (overrides[card.id]?.isFavorite ?? card.userState?.isFavorite === true)
      : (overrides[card.id]?.inWatchlist ?? card.userState?.inWatchlist === true);
  return !current;
}

export function HomeShell({
  snapshot,
  menuCommand,
  serverUnavailable = !!snapshot.interruption,
}: {
  serverUnavailable?: boolean;
  snapshot: AppStateSnapshot;
  /** A native menu command aimed at the home screen (Settings / Switch Profile). */
  menuCommand?: HomeCommand;
}) {
  const bridge = useBridge();
  const manageServers = useServerManager();
  const [route, setRoute] = useState<Route>({ kind: "section", sidebar: "home" });
  // The current route, readable from long-lived callbacks (bridge events,
  // menu commands) without re-subscribing whenever the route changes.
  const routeRef = useRef(route);
  routeRef.current = route;
  // Pages visited before the current one, newest last: the back button walks
  // this stack (title → person → title → home, search, etc.).
  const [history, setHistory] = useState<Route[]>([]);
  // The scrolling page element and the per-page scroll memory: returning to a
  // page (Back, a title's neighbour, after playback) restores where it was.
  const pageRef = useRef<HTMLElement>(null);
  // A filter refines the current query without navigating the scrolling page.
  const scrollKey = routeKey(
    route.kind === "search" && route.query.trim() ? { ...route, scope: undefined } : route,
  );
  // Search refinements keep the same view, with scroll memory for each query.
  const pageKey =
    route.kind === "search"
      ? route.query.trim()
        ? "search:results"
        : "search:explore"
      : scrollKey;
  useScrollRestoration(pageRef, scrollKey, route.kind === "section" && !!route.calendarTarget);
  useFocusRestoration(pageRef, pageKey);
  // Navigates to a page. Moving between top-level sidebar sections resets the
  // history (they are peers, not a trail); drilling into a title, person,
  // section browser or search pushes the page being left so Back can return.
  const navigate = useCallback((next: Route) => {
    setRoute((current) => {
      const change = routeChange(current, next);
      if (change === "none") return current;
      if (next.kind === "section") {
        // Top-level destinations are peers: moving to one starts a fresh trail.
        setHistory([]);
      } else if (change === "push") {
        setHistory((stack) => [...stack, current].slice(-50));
      }
      return next;
    });
  }, []);
  const goBack = useCallback(() => {
    setHistory((stack) => {
      const previous = stack[stack.length - 1];
      if (!previous) return stack;
      setRoute(previous);
      return stack.slice(0, -1);
    });
  }, []);
  // Back appears only when drilled into something (a title, person, section
  // browser or search), not for top-level sidebar pages.
  const isNestedRoute = route.kind !== "section";
  const canGoBack = isNestedRoute && history.length > 0;
  // The menu bar dims Back when there is nowhere to go.
  useEffect(() => {
    void bridge.send(Commands.macSetCanGoBack, { canGoBack }).catch(() => {});
  }, [bridge, canGoBack]);
  const leavePage = () => {
    const ownBack = backRoute(route);
    if (ownBack) navigate(ownBack);
    else goBack();
  };
  const [menuOpen, setMenuOpen] = useState(false);
  const accountTriggerRef = useRef<HTMLDivElement>(null);
  const [accountMenuAnchor, setAccountMenuAnchor] = useState<{
    bottom: number;
    right: number;
  } | null>(null);
  const accountMenuRef = useRef<HTMLDivElement>(null);
  /** Focus returns to the button first, so a dialog the menu opens can hand it
   * back there when it closes. */
  const closeAccountMenu = useCallback(() => {
    setMenuOpen(false);
    accountTriggerRef.current?.querySelector("button")?.focus({ preventScroll: true });
  }, []);

  // Give every scrolling surface the native macOS scrollbar behaviour: it
  // appears while scrolling and fades out once the gesture settles.
  useEffect(() => installScrollbarAutoHide(), []);
  // A title changed on the server (a match applied, metadata saved): re-read
  // the Home page so its cards show the new facts, and let the screen under
  // the dialog re-read itself through the same notice. The quiet `refresh`
  // keeps the current cards on screen while the fresh layout lands (no
  // skeleton flash while a dialog is open over the page).
  useTitleChangeRefresh(() => home.refresh());
  useBridgeEvent(Events.homePreferencesChanged, () => void home.refresh());
  // Playback stops (this session's stop settled, or another client's stop via
  // Silo's realtime `user_state` channel): re-read Home quietly so Continue
  // Watching and Next Up show the latest progress without remounting the page
  // or losing its scroll position.
  usePlaybackSurfaceRefresh(() => home.refresh());
  // Per-item `catalog.item.changed` events from Silo's realtime catalog
  // channel: clear an item's loading treatment on `metadata_updated`.
  useCatalogItemEvents();
  const updatingLibraries = useUpdatingLibraries();
  // The server's catalog changed: re-read Home in place so new titles appear,
  // removed ones leave and the sidebar lists the profile's current libraries.
  useCatalogChangeRefresh(() => home.sync());
  // One item's artwork changed through the metadata editor's Images tab: the
  // item's fresh poster/backdrop/still URL(s) apply to every mounted
  // representation of that item in place, without re-reading any listing.
  useArtworkChangedEvents();
  useBridgeEvent(Events.seriesInvalidated, invalidateSeriesCounts);
  // Discard per-item snapshots and outstanding series reads when leaving the profile.
  useEffect(
    () => () => {
      resetItemRefreshStates();
      resetItemProcessing();
      resetArtworkUpdates();
      resetSeriesCounts();
    },
    [],
  );

  // Position the account menu under its trigger each time it opens (the menu
  // itself is portaled to the body so no ancestor's overflow can clip it).
  useEffect(() => {
    if (!menuOpen) return;
    const trigger = accountTriggerRef.current;
    if (!trigger) return;
    const rect = trigger.getBoundingClientRect();
    setAccountMenuAnchor({ bottom: rect.bottom, right: window.innerWidth - rect.right });
    focusFirstMenuItem(accountMenuRef.current);
  }, [menuOpen]);
  const [searchText, setSearchText] = useState("");
  const [scopeOverride, setSearchScope] = useState<SearchScope | undefined>(undefined);
  const searchInput = useRef<HTMLInputElement>(null);
  const profileID = snapshot.profile?.id;
  const account = snapshot.account;
  const profile = snapshot.profile;
  // Admin options follow Silo's acting-admin policy: the admin role on the
  // household's primary profile only. Any other profile on an admin's account
  // is a regular viewer, and offering admin controls there would leak that
  // admin-only activity exists.
  const actingAdmin = isActingAdmin(account, profile);
  // The home payload belongs to one profile. Keying the request by profile
  // re-reads it if this shell is ever reused across a profile change instead
  // of showing the previous profile's page or a stale empty state.
  const appearance = useProfileAppearance(profileID);
  const defaultScope = appearance["search.media_scope"] ?? "video";
  const searchScope = scopeOverride ?? defaultScope;
  useEffect(() => setSearchScope(undefined), [defaultScope]);
  const home = useCommandState<HomeState>(Commands.homeLayout, {}, profileID);
  const [refreshingHome, setRefreshingHome] = useState(false);
  // A year on any card or title page. The value stays the same between routes,
  // so that navigating does not redraw every card.
  const profileLibraries = home.data?.libraries;
  const yearNavigation = useMemo(
    () => ({
      canOpen: (kind: string) =>
        libraryIDForTitleKind(
          routeRef.current,
          profileLibraries && { libraries: profileLibraries },
          kind,
        ) !== undefined,
      open: (year: number, kind: string) => {
        const next = filteredLibraryRoute(
          routeRef.current,
          profileLibraries && { libraries: profileLibraries },
          kind,
          yearFilter(year),
        );
        if (next) navigate(next);
      },
    }),
    [profileLibraries, navigate],
  );
  const downloadsLibrary = useCommandState<DownloadsLibraryState>(
    Commands.downloadsLibrary,
    { refresh: false },
    profileID,
  );
  useBridgeEvent<DownloadsLibraryState>(Events.downloadsLibraryChanged, downloadsLibrary.replace);
  useBridgeEvent<DownloadQualityOutcomePayload>(Events.downloadsQualityOutcome, (payload) => {
    const toast = qualityOutcomeToast(payload);
    if (toast) showToast(toast);
  });
  // Whether this account may curate metadata (administrator or the
  // `metadata_curation` permission): the card menu offers "Edit Metadata…"
  // only then. The capabilities are re-read when the profile or the account's
  // authority changes.
  // The On Now rows the server places among the Home sections.
  const liveTVRows = useCommandState<LiveTVHomeRows>(Commands.liveTVHomeRows, {}, profileID);
  useBridgeEvent(Events.liveTVChanged, () => void liveTVRows.sync());
  const liveTVState = useCommandState<LiveTVState>(Commands.liveTVState, undefined, profileID);
  useBridgeEvent<LiveTVState>(Events.liveTVStateChanged, (state) => {
    liveTVState.replace(state);
    void liveTVRows.sync();
  });
  const hasLiveTV = liveTVState.data?.availability === "available";
  const [liveTVMenuOpen, setLiveTVMenuOpen] = useState(false);
  const [customisingLiveTV, setCustomisingLiveTV] = useState(false);
  const canLoadLiveTVLineup = hasLiveTV && !serverUnavailable;
  const loadLiveTVLineup =
    canLoadLiveTVLineup &&
    (liveTVMenuOpen ||
      customisingLiveTV ||
      (route.kind === "section" && route.sidebar === "liveTV"));
  const liveTVLineup = useCommandState<LiveTVLineup>(Commands.liveTVLineup, undefined, profileID, {
    enabled: loadLiveTVLineup,
  });
  useBridgeEvent(Events.liveTVChanged, () => {
    if (loadLiveTVLineup) void liveTVLineup.sync();
  });
  useEffect(() => {
    if (!canLoadLiveTVLineup) {
      setCustomisingLiveTV(false);
    }
  }, [canLoadLiveTVLineup]);
  const personalSupport = useCommandState<PersonalSupport>(
    Commands.personalSupport,
    {},
    profileID,
  ).data;
  const [personalDialog, setPersonalDialog] = useState<"requests" | "inbox" | "homeLayout">();
  const metadataCaps = useCommandState<MetadataCapabilities>(
    Commands.metadataCapabilities,
    {},
    JSON.stringify([profileID, actingAdmin, account?.canCurateMetadata]),
  );
  // The recap's year and season follow the Mac's date and time zone.
  const wrapped = useCommandState<WrappedState>(
    Commands.wrappedState,
    {},
    JSON.stringify([profileID, useLocalDay()]),
  ).data;
  const wrappedYear = wrapped?.available ? wrapped.year : undefined;
  const [unwrapping, setUnwrapping] = useState<{ year: number; origin: TakeoverOrigin }>();
  const closeWrapped = useCallback(() => setUnwrapping(undefined), []);
  const openWrapped =
    wrappedYear !== undefined
      ? (from: Element) => {
          const box = from.getBoundingClientRect();
          setUnwrapping({
            year: wrappedYear,
            origin: { x: box.left + box.width / 2, y: box.top + box.height / 2 },
          });
        }
      : undefined;
  const canEditMetadata = metadataCaps.data?.canCurate === true;
  const [editingMetadataID, setEditingMetadataID] = useState<string | undefined>(undefined);
  const [matchingItemID, setMatchingItemID] = useState<string | undefined>(undefined);
  const [confirmingSignOut, setConfirmingSignOut] = useState(false);
  // Settings is its own full-screen sheet over the browsing screen; the page
  // underneath (route, scroll, history) stays exactly as it was.
  const [settingsOpen, setSettingsOpen] = useState(false);
  // The section a link asked for. Otherwise Settings opens where it was left.
  const [settingsSection, setSettingsSection] = useState<SettingsSection>();
  const editMetadata = useCallback((card: CatalogCardPayload) => setEditingMetadataID(card.id), []);
  const closeMetadataEditor = useCallback(() => setEditingMetadataID(undefined), []);
  const editItemMetadata = useCallback((itemID: string) => setEditingMetadataID(itemID), []);
  const matchItem = useCallback((card: CatalogCardPayload) => setMatchingItemID(card.id), []);
  const matchItemByID = useCallback((itemID: string) => setMatchingItemID(itemID), []);
  const closeMatchDialog = useCallback(() => setMatchingItemID(undefined), []);

  // Give the mark time to finish on fast loads, but never hold up an error.
  const [splash, setSplash] = useState<"showing" | "leaving" | "gone">("showing");
  const splashShownAt = useRef(Date.now());
  const homeReady = home.data !== undefined;
  const homeFailed = !homeReady && home.error !== undefined;
  // Live TV rows can stand at the top of Home, so they get a moment to arrive
  // before the page is uncovered instead of pushing it down afterwards.
  const [liveTVLate, setLiveTVLate] = useState(false);
  useEffect(() => {
    if (!homeReady) return;
    const timer = window.setTimeout(() => setLiveTVLate(true), 1_500);
    return () => window.clearTimeout(timer);
  }, [homeReady]);
  const liveTVReady = liveTVRows.settled || liveTVLate;
  useEffect(() => {
    // A pending Home read must never cover the banner or local Downloads.
    if (serverUnavailable) {
      setSplash("gone");
      return;
    }
    if (splash === "leaving") {
      const done = window.setTimeout(() => setSplash("gone"), 180);
      return () => window.clearTimeout(done);
    }
    if (splash === "gone" || (!homeReady && !homeFailed)) return;
    if (homeReady && !liveTVReady) return;
    if (homeFailed || prefersReducedMotion()) {
      setSplash("gone");
      return;
    }
    const wait = Math.max(0, 700 - (Date.now() - splashShownAt.current));
    const leave = window.setTimeout(() => setSplash("leaving"), wait);
    return () => window.clearTimeout(leave);
  }, [splash, homeReady, homeFailed, liveTVReady, serverUnavailable]);

  // A title's backdrop is a header wash painted at the shell level, behind the
  // toolbar and the title's header/cast block, rather than page content. The
  // title page reports the URL and the measured height of that block, so the
  // wash stops just below the cast.
  const [backdrop, setBackdrop] = useState<
    { itemID: string; url?: string; glow: boolean; headerHeight?: number } | undefined
  >(undefined);
  // Keep the loaded title on its history entry so Back can select its library
  // immediately, even before the detail screen reports its data again.
  const setSidebarTitle = useCallback((title: SidebarTitle) => {
    setRoute((current) => {
      if (current.kind !== "title" || current.itemID !== title.id) return current;
      if (current.sidebarTitle?.id === title.id && current.sidebarTitle.kind === title.kind)
        return current;
      return { ...current, sidebarTitle: title };
    });
  }, []);
  const activeTitleID = route.kind === "title" ? route.itemID : undefined;
  const backdropForRoute =
    activeTitleID && backdrop?.itemID === activeTitleID ? backdrop : undefined;
  // While a newly opened title has not reported yet, keep the previous title's
  // wash on screen so moving between episodes crossfades rather than blanking.
  const displayedBackdrop = activeTitleID ? (backdropForRoute ?? backdrop) : undefined;
  useEffect(() => {
    if (!activeTitleID) setBackdrop(undefined);
  }, [activeTitleID]);

  // Whether the active backdrop is bright enough behind the text to need a
  // dark scrim, measured once per backdrop URL. Undefined while unknown.
  const backdropURL = displayedBackdrop?.url;
  const [backdropScrim, setBackdropScrim] = useState<{ url: string; scrim: number } | undefined>(
    undefined,
  );
  useEffect(() => {
    if (!backdropURL) return;
    let cancelled = false;
    analyzeBackdropImage(backdropURL)
      .then((result) => {
        if (cancelled) return;
        setBackdropScrim(
          result?.bright && result.scrim > 0
            ? { url: backdropURL, scrim: result.scrim }
            : undefined,
        );
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [backdropURL]);
  const activeScrim =
    backdropURL && backdropScrim?.url === backdropURL ? backdropScrim.scrim : undefined;
  const showBackdrop = useCallback(
    (
      itemID: string,
      url: string | undefined,
      headerHeight: number | undefined,
      posterURL?: string,
    ) => {
      const glow = !!snapshot.posterGlow;
      const source = glow ? posterURL : url;
      setBackdrop((current) => {
        if (
          current?.itemID === itemID &&
          current.url === source &&
          current.glow === glow &&
          current.headerHeight === headerHeight
        ) {
          return current;
        }
        return { itemID, url: source, glow, headerHeight };
      });
    },
    [snapshot.posterGlow],
  );
  const shownBackdrop = displayedBackdrop?.url
    ? {
        url: displayedBackdrop.url,
        glow: displayedBackdrop.glow,
        headerHeight: displayedBackdrop.headerHeight,
        scrim: activeScrim,
      }
    : undefined;
  useEffect(() => {
    setRoute({ kind: "section", sidebar: "home" });
    setHistory([]);
    setSearchText("");
    setSearchScope(undefined);
    setMenuOpen(false);
  }, [profileID]);

  // The native player's header asks to open a title. Remembering the page the
  // viewer was on keeps the sidebar destination and Back journey intact.
  useBridgeEvent<NavigationPayload>(Events.navigation, (payload) => {
    if (serverUnavailable) return;
    navigate({ kind: "title", itemID: payload.itemID, from: routeRef.current });
  });

  // The Dock and app menu share the same navigation as the toolbar and sidebar.
  useEffect(() => {
    if (!menuCommand) return;
    if (menuCommand.command === "back") {
      // A dialog or sheet covers the page, so the page stays where it is.
      if (canGoBack && !document.querySelector('[aria-modal="true"]')) leavePage();
      return;
    }
    setMenuOpen(false);
    setUnwrapping(undefined);
    if (menuCommand.command === "search") {
      setSettingsOpen(false);
      const frame = requestAnimationFrame(() => {
        searchInput.current?.focus();
        searchInput.current?.select();
      });
      return () => cancelAnimationFrame(frame);
    } else if (menuCommand.command === "favorites" || menuCommand.command === "downloads") {
      setSettingsOpen(false);
      openSidebar(menuCommand.command);
    } else if (menuCommand.command === "settings") {
      setSettingsOpen(true);
    } else if (menuCommand.command === "switchProfile") {
      void bridge.send(Commands.profileSwitch, {}).catch(() => {});
    }
  }, [menuCommand?.nonce, bridge]);

  usePopover({
    open: menuOpen,
    onClose: closeAccountMenu,
    trigger: accountTriggerRef,
    popover: accountMenuRef,
  });
  useEffect(() => {
    if (!menuOpen) return;
    const onResize = () => setMenuOpen(false);
    window.addEventListener("resize", onResize);
    return () => window.removeEventListener("resize", onResize);
  }, [menuOpen]);

  const searchLocation = route.kind === "search" ? route : null;
  const submittedQuery = searchLocation?.query;
  const submittedScope = searchLocation?.scope;
  useEffect(() => {
    if (submittedQuery !== undefined) setSearchText(submittedQuery);
  }, [submittedQuery]);
  useEffect(() => {
    if (submittedQuery !== undefined) setSearchScope(submittedScope);
  }, [submittedQuery, submittedScope]);

  const submitSearch = (query: string, scope: SearchScope) => {
    const from = searchLocation ? searchLocation.from : route;
    navigate({ kind: "search", query, scope, from });
  };

  // The genre chip on the search results: a change of filter on the same
  // query replaces the route in place (no extra history entry) and survives a
  // trip into a title and back.
  const setSearchGenre = (genre: string | undefined) => {
    if (route.kind !== "search") return;
    if (genre === route.genre) return;
    navigate({ ...route, genre });
  };
  const setSearchLetter = (letter: string | undefined) => {
    if (route.kind !== "search" || letter === route.letter) return;
    navigate({ ...route, letter });
  };
  const clearSearchFilters = () => {
    if (route.kind === "search") navigate({ ...route, genre: undefined, letter: undefined });
  };

  // Clearing the query empties the field and resets the search route in place
  // — the viewer stays on the search page (the suggestions view). With
  // nothing left to clear (Escape on an empty field), the search closes back
  // to the page it opened over.
  const clearSearch = () => {
    setSearchScope(undefined);
    setSearchText("");
    navigate(clearedSearchRoute(route));
  };

  /** A card says what it opens, so the page can load in the right shape. */
  const openTitle = (itemID: string, kind?: CatalogCardPayload["kind"]) =>
    navigate({
      kind: "title",
      itemID,
      from: route,
      ...(kind && { sidebarTitle: { id: itemID, kind } }),
    });
  const openCollection = (target: CollectionOpenTarget) =>
    navigate({
      kind: "collection",
      collectionID: target.id,
      source: target.source,
      title: target.title,
      edit: target.edit ? true : undefined,
      from: route,
    });

  // Empty-state actions: one step that moves the user somewhere useful.
  // "Browse libraries" and "Go to Home" are plain sidebar destinations.
  // Entering a library through normal navigation resolves the viewer's default
  // library tab (falling back to Library when Collections is unavailable).
  // Explicit destinations (such as a genre link with `tab: "library"`) keep
  // their own tab and filters.
  const openSidebar = (id: SidebarId) => {
    if (id.startsWith("library:")) {
      navigate({
        kind: "section",
        sidebar: id,
        tab: resolveLibraryEntryTab({
          preference: snapshot.defaultLibraryTab,
          collectionsAvailable: snapshot.collectionsAvailable === true,
        }),
      });
      return;
    }
    navigate({ kind: "section", sidebar: id });
  };
  const firstLibrary = home.data?.libraries[0];
  const firstLibraryDestination: SidebarId | undefined = firstLibrary
    ? (`library:${firstLibrary.id}` as SidebarId)
    : undefined;
  const openSection = (location: {
    sectionID: string;
    scope: "home" | "library";
    libraryID?: string;
    title: string;
  }) => navigate({ kind: "browse", ...location });

  const playCard = (card: CatalogCardPayload) => {
    if (card.isSeries) {
      void bridge.send(Commands.playbackStartSeries, { seriesID: card.id }).catch(() => {});
    } else if (card.isDirectlyPlayable) {
      void bridge.send(Commands.playbackStartItem, { itemID: card.id }).catch(() => {});
    }
  };

  // "Play from beginning" on a Continue Watching card: skip the resume prompt
  // and start the item at 0.
  const playFromBeginning = (card: CatalogCardPayload) => {
    if (card.isDirectlyPlayable) {
      void bridge
        .send(Commands.playbackStartItem, { itemID: card.id, fromBeginning: true })
        .catch(() => {});
    }
  };

  // Library management (Scan Library Files / metadata refresh) on each
  // library's own sidebar menu: acting-administrator only. A finished refresh
  // or accepted scan shows a toast, and a completed refresh reloads Home so its
  // cards pick up the new metadata.
  const openAdmin = () =>
    void bridge.send(Commands.openAdmin, {}).catch((error) =>
      showToast({
        message: withReason(t("Could not open the admin panel."), reasonFrom(error)),
        tone: "error",
      }),
    );
  const libraryAdmin = useLibraryAdmin(
    actingAdmin,
    (libraryID) => home.data?.libraries.find((library) => library.id === libraryID)?.name,
    () => home.reload(),
  );
  // Right-click "Add to / Remove from Favourites" and Watchlist on any card.
  // Native toggles the flag and answers the new value; the card's flag is
  // patched in place through the card-flags context so every card showing it
  // updates immediately, without reloading or remounting the screen, and a
  // toast confirms. The next server read refreshes the stored values.
  const [confirmedFlags, setCardFlags] = useState<CardFlagOverrides>({});
  const { flags: pressed, setFlag } = useOptimisticFlags();
  /** What the server confirmed, under what was pressed and is still saving. */
  const cardFlags = useMemo(() => {
    const merged = { ...confirmedFlags };
    for (const [key, value] of Object.entries(pressed)) {
      const at = key.indexOf(":");
      const id = key.slice(at + 1);
      const flag = key.slice(0, at) === "favorite" ? "isFavorite" : "inWatchlist";
      merged[id] = { ...merged[id], [flag]: value };
    }
    return merged;
  }, [confirmedFlags, pressed]);
  // Flips the flag the card shows; resolves true when the server confirmed
  // the new value. The target value is sent with the command so the write is
  // the same with or without a card on the Home rows: the watchlist grid, a
  // library listing and search all offer this menu for items Home may not
  // hold. A confirmed watchlist change drops the cached watchlist grid
  // natively, so a screen showing it can re-read its list.
  const toggleCard = (
    kind: "favorite" | "watchlist",
    card: CatalogCardPayload,
  ): Promise<boolean> => {
    // The card's current flag tells whether this press is adding or removing.
    // It shows at once, and the server's answer confirms it.
    const pressedValue = nextCardFlag(kind, card, cardFlags);
    const name = cardActionName(card);
    const operation = `${kind}:${card.id}`;
    const write = async (target: boolean): Promise<boolean | undefined> => {
      const fail = (reason?: string) => {
        showToast({ message: listUnchanged(kind, name, target, reason), tone: "error", operation });
        return undefined;
      };
      return bridge
        .send<CardToggleResult>(Commands.homeToggleCard, { kind, itemID: card.id, value: target })
        .then((result) => {
          if (!result.accepted || result.added === undefined) return fail(result.failureMessage);
          const added = result.added;
          setCardFlags((current) => ({
            ...current,
            [card.id]: {
              ...current[card.id],
              ...(kind === "favorite" ? { isFavorite: added } : { inWatchlist: added }),
            },
          }));
          showToast({ message: listChanged(kind, name, added), tone: "success", operation });
          return added;
        })
        .catch((error: unknown) => fail(reasonFrom(error)));
    };
    return setFlag(operation, pressedValue, write).then((confirmed) => confirmed !== undefined);
  };
  const toggleFavorite = (card: CatalogCardPayload) => toggleCard("favorite", card);
  const toggleWatchlist = (card: CatalogCardPayload) => toggleCard("watchlist", card);
  // A watchlist write confirmed from a title page (its own action, or an
  // episode row on a series page) patches the shared card flags in place so
  // every poster card showing that item — its context menu's Add to / Remove
  // from Watchlist label — follows along without a reload.
  const watchlistChanged = useCallback((itemID: string, inWatchlist: boolean) => {
    setCardFlags((current) => ({
      ...current,
      [itemID]: { ...current[itemID], inWatchlist },
    }));
  }, []);
  // The same for a favourites write confirmed from a title page: patch the
  // shared card flags so every poster card showing that item follows along.
  const favoriteChanged = useCallback((itemID: string, isFavorite: boolean) => {
    setCardFlags((current) => ({
      ...current,
      [itemID]: { ...current[itemID], isFavorite },
    }));
  }, []);
  const updateCardFlags = useCallback((cardIDs: string[], change: CardFlagOverride) => {
    setCardFlags((current) => ({
      ...current,
      ...Object.fromEntries(cardIDs.map((id) => [id, { ...current[id], ...change }])),
    }));
  }, []);
  const editMetadataAction = canEditMetadata ? editMetadata : undefined;
  const matchItemAction = canEditMetadata ? matchItem : undefined;
  const editItemMetadataAction = canEditMetadata ? editItemMetadata : undefined;
  const matchItemByIDAction = canEditMetadata ? matchItemByID : undefined;
  // A match or a rebuild can move a title to another identity. Its old page
  // would answer "not found", so follow it, but only from that very page.
  useBridgeEvent<TitleChangedPayload | undefined>(Events.titleChanged, (payload) => {
    const contentID = payload?.contentID;
    if (!contentID) return;
    setRoute((page) =>
      page.kind === "title" && page.itemID === payload.itemID
        ? { ...page, itemID: contentID }
        : page,
    );
  });
  // Per-item "Refresh Metadata" (this item only): the same curation guard as
  // Edit Metadata — a regular account that may not curate never sees it.
  // A completed refresh also triggers `catalog.titleChanged`, which screens
  // listen to and re-read the item.
  const itemRefresh = useItemMetadataRefresh(canEditMetadata);
  const refreshMetadataAction = canEditMetadata
    ? (card: CatalogCardPayload) => itemRefresh.refresh(card.id, cardActionName(card))
    : undefined;
  const refreshItemMetadataAction = canEditMetadata
    ? (itemID: string, title: string) => itemRefresh.refresh(itemID, title)
    : undefined;

  // "Remove from Continue Watching" (custom context menu): ask native to
  // dismiss the card, take the updated page it answers with, and confirm with
  // a toast (or say why it could not be removed). The Toast's own timer
  // dismisses it with the slide-down exit.
  const [removingIDs, setRemovingIDs] = useState<Set<string>>(new Set());
  const removeFromContinueWatching = (card: CatalogCardPayload) => {
    if (removingIDs.has(card.id)) return;
    setRemovingIDs((current) => new Set(current).add(card.id));
    const settle = (apply: () => void, message: string, tone: "success" | "error") => {
      apply();
      setRemovingIDs((current) => {
        const next = new Set(current);
        next.delete(card.id);
        return next;
      });
      showToast({ message, tone, operation: `continueWatching:${card.id}` });
    };
    bridge
      .send<HomeState>(Commands.homeDismiss, { surface: "continue_watching", itemID: card.id })
      .then((next) => {
        if (next?.rows && isInContinueWatching(next, card.id)) {
          settle(
            () => home.reload(),
            t("Could not remove “{title}” from Continue Watching.", { title: card.headline }),
            "error",
          );
          return;
        }
        settle(
          () => {
            if (next && Array.isArray(next.rows)) {
              home.replace(next);
            } else {
              home.reload();
            }
          },
          t("“{title}” has been removed from Continue Watching.", { title: card.headline }),
          "success",
        );
      })
      .catch((error) => {
        // Native throws with Silo's own reason (status, problem detail and
        // field errors) when the request is refused or fails.
        const message = withReason(
          t("Could not remove “{title}” from Continue Watching.", { title: card.headline }),
          reasonFrom(error),
        );
        settle(() => {}, message, "error");
      });
  };

  const selectSidebar = (id: string) => {
    setMenuOpen(false);
    setSearchScope(undefined);
    setSearchText("");
    openSidebar(id as SidebarId);
  };

  const homeDestination: SidebarDestination = { id: "home", title: t("Home"), icon: "home" };
  // An administrator's own scan or refresh is named; anyone else sees only
  // that the library's changes are arriving.
  const libraryActivity = (id: string): Pick<SidebarDestination, "busy" | "activityLabel"> => {
    if (actingAdmin && libraryAdmin.isRefreshing(id)) {
      return { busy: true, activityLabel: t("Refreshing metadata…") };
    }
    if (actingAdmin && libraryAdmin.isScanning(id)) {
      return { busy: true, activityLabel: t("Scanning library files…") };
    }
    if (updatingLibraries.includes(id)) {
      return { busy: true, activityLabel: t("Updating library…") };
    }
    return {};
  };
  const libraries: SidebarDestination[] = (home.data?.libraries ?? []).map((l) => ({
    disabled: serverUnavailable,
    id: `library:${l.id}`,
    title: l.name,
    icon:
      l.kind === "audiobooks"
        ? ("audiobook" as const)
        : l.kind === "movies"
          ? ("movies" as const)
          : l.kind === "tvShows"
            ? ("tv" as const)
            : ("library" as const),
    ...libraryActivity(l.id),
  }));
  const downloadActivity = summarizeDownloadActivity(downloadsLibrary.data?.entries ?? []);
  const pendingRegistrations = downloadsLibrary.data?.pendingRegistrations;
  const downloadCount = downloadActivity.activeCount + (pendingRegistrations?.length ?? 0);
  const secondary = secondaryDestinations().map((destination) => {
    if (destination.id !== "downloads") return { ...destination, disabled: serverUnavailable };
    if (downloadCount === 0) return destination;
    const percent = Math.round(downloadActivity.aggregateProgress * 100);
    const countLabel =
      downloadCount === 1
        ? t("1 active download")
        : t("{count} active downloads", { count: String(downloadCount) });
    return {
      ...destination,
      progress: downloadActivity.aggregateProgress,
      progressIndeterminate: downloadActivity.indeterminate,
      activityLabel:
        downloadActivity.indeterminate || downloadActivity.activeCount === 0
          ? countLabel
          : `${countLabel} · ${percent}%`,
    };
  });
  // The profile's sidebar arrangement (pins, order, hidden items). The server
  // is the source of truth for which items exist: anything the server no
  // longer lists (a library the profile lost access to) drops out of the
  // sidebar and out of the saved preference, whatever it asked for.
  const layoutScope: SidebarLayoutScope = {
    server: snapshot.server?.serverID ?? snapshot.server?.baseURL,
    account: snapshot.account?.id ?? snapshot.account?.username,
    profile: profileID,
  };
  const serverDestinationIDs = [homeDestination, ...libraries, ...secondary].map((item) => item.id);
  // Only an authoritative item list may prune the saved arrangement: while
  // Home is still loading, or its load or library read failed, `libraries` is
  // not the server's list and a saved pin/order/hidden entry for a library
  // must be kept (it simply is not drawn until the library is known). Pruning
  // against an incomplete list would wipe the user's arrangement the moment
  // the shell mounts (app launch, profile switch) or a refresh hits a blip.
  const sidebarItemListKnown = isSidebarItemListKnown(home.data, profileID);
  const {
    layout: sidebarLayout,
    setLayout: setSidebarLayout,
    compact,
    setCompact,
  } = useSidebarLayout(layoutScope, serverDestinationIDs, sidebarItemListKnown);
  // Storage may be unavailable. Keep the toggle usable for this shell's lifetime.
  const [temporaryCompact, setTemporaryCompact] = useState<boolean>();
  const editKey =
    sidebarItemListKnown && sidebarLayoutKey(layoutScope)
      ? JSON.stringify([sidebarLayoutKey(layoutScope), serverDestinationIDs, sidebarLayout])
      : null;
  const [editingKey, setEditingKey] = useState<string | null>(null);
  const editingSidebar = editingKey !== null && editingKey === editKey;
  const editButton = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    if (editingKey && editingKey !== editKey) setEditingKey(null);
  }, [editingKey, editKey]);
  const closeEditor = () => {
    setEditingKey(null);
    requestAnimationFrame(() => editButton.current?.focus());
  };
  const sidebarCompact = !editingSidebar && (temporaryCompact ?? compact);
  const toggleSidebar = () => {
    const next = !sidebarCompact;
    if (setCompact(next)) {
      setTemporaryCompact(undefined);
    } else {
      setTemporaryCompact(next);
      showToast({
        message: t("The sidebar layout could not be saved on this Mac."),
        tone: "error",
        operation: "sidebar",
      });
    }
  };
  const arranged = arrangeSidebar(sidebarLayout, serverDestinationIDs);
  const destinationsByID = new Map<string, SidebarDestination>(
    [homeDestination, ...libraries, ...secondary]
      .filter((item) => item.id !== "liveTV" || hasLiveTV)
      .map((item) => [item.id, item]),
  );
  const pinnedDestinations = arranged.pinned
    .map((id) => destinationsByID.get(id))
    .filter((item): item is SidebarDestination => item !== undefined);
  const visibleDestinations = arranged.visible
    .map((id) => destinationsByID.get(id))
    .filter((item): item is SidebarDestination => item !== undefined);
  // Keep a hidden Downloads destination reachable without changing the saved layout.
  if (serverUnavailable && sidebarLayout.hidden.includes("downloads")) {
    const downloads = destinationsByID.get("downloads");
    if (downloads) visibleDestinations.push(downloads);
  }
  // Home is folded into the first group (the pinned items if any, else the
  // other visible items) so it is grouped with the navigation.
  const sidebarGroups: SidebarGroup[] = [
    ...(pinnedDestinations.length > 0
      ? [{ kind: "pinned" as const, destinations: pinnedDestinations }]
      : []),
    { kind: "visible" as const, destinations: visibleDestinations },
  ];
  const isPinned = (id: string) => sidebarLayout.pinned.includes(id);
  const homeReadPending = !home.settled || refreshingHome;
  const refreshHome = async () => {
    if (serverUnavailable || homeReadPending) return;
    setRefreshingHome(true);
    try {
      const readHome = home.data
        ? home.refresh({ refresh: true }, { reportError: true })
        : home.reload({ refresh: true });
      await Promise.all([readHome, hasLiveTV && liveTVRows.sync()]);
    } finally {
      setRefreshingHome(false);
    }
  };
  const homeFailure =
    home.data && home.error
      ? { title: t("Unable to load Home"), message: home.error.message, canRetry: true }
      : home.data?.failure;
  const sidebarDestinationMenu = (destination: SidebarDestination) => {
    if (destination.id === homeDestination.id) {
      return {
        items: [
          {
            id: "refresh",
            label: homeReadPending ? t("Refreshing…") : t("Refresh"),
            icon: "refresh" as const,
            disabled: serverUnavailable || homeReadPending,
          },
          {
            id: "editHome",
            label: t("Edit Home"),
            icon: "pencil" as const,
            disabled: serverUnavailable,
          },
        ],
        onSelect: (action: string) => {
          if (serverUnavailable) return;
          if (action === "editHome") setPersonalDialog("homeLayout");
          if (action === "refresh") void refreshHome();
        },
      };
    }
    const pinned = isPinned(destination.id);
    const isLiveTV = destination.id === "liveTV";
    // A library's own menu carries its management actions (Plex's placement):
    // Scan Library Files and the two metadata refreshes, grouped after the sidebar
    // arrangement actions with a separator, and offered only to the acting
    // administrator. Ordinary users never see them.
    const libraryID = destination.id.startsWith("library:")
      ? destination.id.slice("library:".length)
      : undefined;
    const libraryName = libraryID
      ? (home.data?.libraries.find((library) => library.id === libraryID)?.name ??
        destination.title)
      : destination.title;
    const scanning = libraryID !== undefined && libraryAdmin.isScanning(libraryID);
    const refreshing = libraryID !== undefined && libraryAdmin.isRefreshing(libraryID);
    const managementItems =
      actingAdmin && libraryID !== undefined
        ? [
            {
              id: "scanLibrary",
              // While running, the label says what is happening and the item
              // is disabled so a redundant submission is prevented.
              label: scanning ? t("Scanning Library Files…") : t("Scan Library Files"),
              icon: "scanLibrary" as const,
              disabled: scanning,
              separatorBefore: true,
            },
            {
              id: "refreshMissing",
              label: refreshing ? t("Refreshing Metadata…") : t("Refresh Missing Metadata"),
              icon: "refreshMetadata" as const,
              disabled: refreshing,
            },
            ...(refreshing
              ? []
              : [
                  {
                    id: "refreshAll",
                    label: t("Refresh All Metadata"),
                    icon: "refreshMetadata" as const,
                  },
                ]),
          ]
        : [];
    return {
      items: [
        ...(isLiveTV
          ? [
              {
                id: "customiseLiveTV",
                label: t("Customise Live TV"),
                icon: "pencil" as const,
                disabled: !liveTVLineup.data,
              },
            ]
          : []),
        ...managementItems,
        {
          id: "pin",
          label: pinned ? t("Unpin from Top") : t("Pin to Top"),
          icon: (pinned ? "unpin" : "pin") as "pin" | "unpin",
          // When management items lead the menu, pin/hide follow them as the
          // separate sidebar-arrangement group.
          separatorBefore: isLiveTV || managementItems.length > 0,
        },
        {
          id: "hide",
          label: t("Hide from Sidebar"),
          icon: "eyeSlash" as const,
          separatorBefore: !isLiveTV && managementItems.length === 0,
        },
      ],
      onOpen: isLiveTV
        ? () => {
            setLiveTVMenuOpen(true);
            if (liveTVLineup.error) void liveTVLineup.reload();
            return () => setLiveTVMenuOpen(false);
          }
        : undefined,
      onSelect: (action: string) => {
        if (action === "customiseLiveTV" && liveTVLineup.data) {
          setCustomisingLiveTV(true);
        } else if (action === "scanLibrary" && libraryID !== undefined) {
          libraryAdmin.scan(libraryID, libraryName);
        } else if (action === "refreshMissing" && libraryID !== undefined) {
          libraryAdmin.refresh(libraryID, libraryName, "quick");
        } else if (action === "refreshAll" && libraryID !== undefined) {
          libraryAdmin.refresh(libraryID, libraryName, "full");
        } else if (action === "pin") {
          const saved = setSidebarLayout(
            toggleSidebarPin(sidebarLayout, serverDestinationIDs, destination.id),
          );
          showToast({
            message: saved
              ? pinned
                ? t("“{title}” has been unpinned from the sidebar.", { title: destination.title })
                : t("“{title}” has been pinned to the top of the sidebar.", {
                    title: destination.title,
                  })
              : withReason(
                  pinned
                    ? t("Could not unpin “{title}”.", { title: destination.title })
                    : t("Could not pin “{title}”.", { title: destination.title }),
                  t("The sidebar layout could not be saved on this Mac."),
                ),
            tone: saved ? "success" : "error",
            operation: "sidebar",
          });
        } else if (action === "hide") {
          // Never strand the user on a page they just hid: selecting it is
          // still possible from routes like a collection or a title link.
          const saved = setSidebarLayout(
            setSidebarHidden(sidebarLayout, serverDestinationIDs, destination.id, true),
          );
          showToast({
            message: saved
              ? t("“{title}” has been hidden from the sidebar.", { title: destination.title })
              : withReason(
                  t("Could not hide “{title}”.", { title: destination.title }),
                  t("The sidebar layout could not be saved on this Mac."),
                ),
            tone: saved ? "success" : "error",
            operation: "sidebar",
            action: saved
              ? { label: t("Undo"), onSelect: () => void setSidebarLayout(sidebarLayout) }
              : undefined,
          });
          if (selectedID === destination.id) navigate({ kind: "section", sidebar: "home" });
        }
      },
    };
  };

  const selectedID = sidebarSelectionFor(route, home.data);
  const serverPageDisabled =
    serverUnavailable && !(route.kind === "section" && route.sidebar === "downloads");
  // Read out when a new page takes focus.
  const pageName = (() => {
    switch (route.kind) {
      case "section":
        return destinationsByID.get(route.sidebar)?.title;
      case "person":
        return route.name;
      case "browse":
      case "collection":
        return route.title;
      case "search":
        return t("Search");
      case "title":
        return t("Title details");
    }
  })();

  const terms = useMemo(() => libraryTerms(home.data?.libraries), [home.data?.libraries]);

  return (
    <LibraryTermsProvider value={terms}>
      <AppearanceContext.Provider value={appearance}>
        <div className="astrid-main">
          <button
            type="button"
            className="astrid-skip-link"
            onClick={() => pageRef.current?.focus({ preventScroll: true })}
          >
            {t("Skip to page")}
          </button>
          <Toolbar
            leading={
              <>
                <Tooltip label={sidebarCompact ? t("Expand sidebar") : t("Collapse sidebar")}>
                  <button
                    type="button"
                    className="astrid-toolbar__toggle"
                    disabled={editingSidebar}
                    onClick={toggleSidebar}
                    aria-label={sidebarCompact ? t("Expand sidebar") : t("Collapse sidebar")}
                    aria-pressed={sidebarCompact}
                  >
                    <Icon name="sidebar" size={19} />
                  </button>
                </Tooltip>
                <AstridLogo className="astrid-toolbar__logo" />
                {canGoBack ? (
                  <Tooltip label={t("Back (⌘[)")}>
                    <button
                      type="button"
                      className="astrid-back-button"
                      onClick={leavePage}
                      aria-label={t("Back")}
                    >
                      <Icon name="chevronLeft" size={16} />
                    </button>
                  </Tooltip>
                ) : null}
              </>
            }
            search={
              <SearchField
                key={profileID}
                disabled={serverUnavailable}
                input={searchInput}
                value={searchText}
                pageQuery={searchLocation?.query}
                onChange={setSearchText}
                scope={
                  searchScope === "video" && !scopeOverride ? "video_with_episodes" : searchScope
                }
                hasLiveTV={hasLiveTV}
                onSubmit={submitSearch}
                onClear={() => {
                  setSearchText("");
                  setSearchScope(undefined);
                  if (searchLocation?.query) {
                    clearSearch();
                    searchInput.current?.focus();
                  }
                }}
                openTitle={openTitle}
                openPerson={(personID, name) =>
                  navigate({ kind: "person", personID, name, ...detailOrigin(route, home.data) })
                }
                playCard={playCard}
              />
            }
            trailing={
              <>
                {wrapped?.showPresent && wrappedYear !== undefined && openWrapped ? (
                  <WrappedPresent
                    key={JSON.stringify([profileID, wrappedYear])}
                    year={wrappedYear}
                    inviting={wrapped.invitationYear !== undefined}
                    ready={splash === "gone" && homeReady && !serverUnavailable}
                    onOpen={openWrapped}
                  />
                ) : null}
                <FullScreenButton />
                {actingAdmin && !serverUnavailable ? (
                  <ServerActivityButton openTitle={openTitle} />
                ) : null}
                <div className="astrid-dropdown" ref={accountTriggerRef}>
                  <button
                    className="astrid-toolbar__account"
                    onClick={() => setMenuOpen((v) => !v)}
                    aria-haspopup="menu"
                    aria-expanded={menuOpen}
                    aria-label={
                      profile?.name
                        ? t("{name}, account menu", { name: profile.name })
                        : t("Account menu")
                    }
                  >
                    <AccountProfilePhoto
                      id={profile?.id}
                      name={profile?.name ?? "?"}
                      photoURL={profile?.profilePhotoURL}
                    />
                    <span
                      className="astrid-toolbar__chevron"
                      data-open={menuOpen || undefined}
                      aria-hidden="true"
                    >
                      <Icon name="chevronDown" size={20} />
                    </span>
                  </button>
                  {menuOpen
                    ? createPortal(
                        <div
                          ref={accountMenuRef}
                          className="astrid-menu astrid-account-menu"
                          role="menu"
                          tabIndex={-1}
                          aria-label={t("Account menu")}
                          onPointerMove={followMenuPointer}
                          onKeyDown={(event) => {
                            if (event.key === "Tab") {
                              event.preventDefault();
                              closeAccountMenu();
                              accountTriggerRef.current?.querySelector("button")?.focus();
                            } else moveMenuFocus(event);
                          }}
                          style={{
                            position: "fixed",
                            top: (accountMenuAnchor?.bottom ?? 52) + 6,
                            right: accountMenuAnchor?.right ?? 12,
                            zIndex: 4000,
                          }}
                        >
                          <div className="astrid-account-menu__identity">
                            <AccountProfilePhoto
                              id={profile?.id}
                              name={profile?.name ?? "?"}
                              photoURL={profile?.profilePhotoURL}
                              size={36}
                            />
                            <div className="astrid-account-menu__who">
                              <span className="astrid-account-menu__profile">
                                {profile?.name ?? t("Profile")}
                              </span>
                              {account?.username ? (
                                <span className="astrid-account-menu__account">
                                  {account.username}
                                </span>
                              ) : null}
                            </div>
                          </div>
                          <div className="astrid-account-menu__divider" role="separator" />
                          {actingAdmin && !serverUnavailable ? (
                            <Tooltip label={t("Opens in your web browser")}>
                              <button
                                className="astrid-account-menu__item astrid-account-menu__item--external"
                                role="menuitem"
                                aria-label={t("Admin Panel")}
                                onClick={() => {
                                  closeAccountMenu();
                                  openAdmin();
                                }}
                              >
                                <Icon name="admin" size={18} />
                                <span>{t("Admin Panel")}</span>
                                <Icon
                                  name="externalLink"
                                  size={16}
                                  className="astrid-account-menu__external"
                                />
                              </button>
                            </Tooltip>
                          ) : null}
                          <button
                            className="astrid-account-menu__item"
                            role="menuitem"
                            onClick={() => {
                              closeAccountMenu();
                              setSettingsOpen(true);
                            }}
                          >
                            <Icon name="settings" size={18} />
                            <span>{t("Settings")}</span>
                          </button>
                          {personalSupport?.requests ? (
                            <button
                              className="astrid-account-menu__item"
                              role="menuitem"
                              disabled={serverUnavailable}
                              onClick={() => {
                                closeAccountMenu();
                                setPersonalDialog("requests");
                              }}
                            >
                              <Icon name="request" size={18} />
                              <span>{t("Requests")}</span>
                            </button>
                          ) : null}
                          {personalSupport?.inbox ? (
                            <button
                              className="astrid-account-menu__item"
                              role="menuitem"
                              disabled={serverUnavailable}
                              onClick={() => {
                                closeAccountMenu();
                                setPersonalDialog("inbox");
                              }}
                            >
                              <Icon name="notifications" size={18} />
                              <span>{t("Notifications")}</span>
                            </button>
                          ) : null}
                          <button
                            className="astrid-account-menu__item"
                            role="menuitem"
                            disabled={serverUnavailable}
                            onClick={() => {
                              closeAccountMenu();
                              void bridge.send(Commands.profileSwitch, {}).catch(() => {});
                            }}
                          >
                            <Icon name="switchProfile" size={18} />
                            <span>{t("Switch Profile")}</span>
                          </button>
                          <button
                            className="astrid-account-menu__item"
                            role="menuitem"
                            onClick={() => {
                              closeAccountMenu();
                              manageServers();
                            }}
                          >
                            <Icon name="servers" size={18} />
                            <span>{t("Manage Servers…")}</span>
                          </button>
                          <button
                            className="astrid-account-menu__item"
                            role="menuitem"
                            data-tone="destructive"
                            onClick={() => {
                              closeAccountMenu();
                              setConfirmingSignOut(true);
                            }}
                          >
                            <Icon name="signOut" size={18} />
                            <span>{t("Sign Out")}</span>
                          </button>
                        </div>,
                        document.body,
                      )
                    : null}
                </div>
              </>
            }
          />

          <DialogPresence>
            {personalDialog === "homeLayout" ? (
              <HomeLayoutDialog onClose={() => setPersonalDialog(undefined)} />
            ) : personalDialog === "requests" ? (
              <RequestsDialog onClose={() => setPersonalDialog(undefined)} openTitle={openTitle} />
            ) : personalDialog === "inbox" ? (
              <InboxDialog onClose={() => setPersonalDialog(undefined)} openTitle={openTitle} />
            ) : null}
          </DialogPresence>

          <DialogPresence>
            {customisingLiveTV && liveTVLineup.data ? (
              <LiveTVSheet
                lineup={liveTVLineup.data}
                homeSections={home.data?.rows ?? []}
                onClose={() => setCustomisingLiveTV(false)}
              />
            ) : null}
          </DialogPresence>

          {editingSidebar ? (
            <SidebarEditor
              destinations={destinationsByID}
              initial={sidebarLayout}
              onCancel={closeEditor}
              onSave={(next) => {
                if (!setSidebarLayout(next)) return false;
                if (
                  selectedID &&
                  next.hidden.includes(selectedID) &&
                  !sidebarLayout.hidden.includes(selectedID)
                )
                  openSidebar("home");
                closeEditor();
                return true;
              }}
            />
          ) : (
            <Sidebar
              footer={
                <Button
                  ref={editButton}
                  variant="subtle"
                  size="sm"
                  icon="pencil"
                  aria-label={t("Edit Sidebar")}
                  disabled={!editKey}
                  onClick={() => setEditingKey(editKey)}
                />
              }
              home={homeDestination}
              groups={sidebarGroups}
              selectedID={selectedID}
              onSelect={selectSidebar}
              compact={sidebarCompact}
              destinationMenu={sidebarDestinationMenu}
              destinationAccessory={(destination) =>
                destination.id === "downloads" && downloadCount > 0 ? (
                  <DownloadActivityButton
                    entries={downloadsLibrary.data?.entries ?? []}
                    pendingRegistrations={pendingRegistrations}
                    activityLabel={destination.activityLabel}
                    onViewDownloads={() => selectSidebar("downloads")}
                  />
                ) : null
              }
            />
          )}

          {/* The title page's backdrop is a header wash behind the toolbar and
            the title's header/cast block, ending and fading out just below
            the cast. The poster glow fills the window instead. */}
          <ShellBackdrop source={shownBackdrop} />
          <div className="astrid-main__content">
            {homeFailure && !serverUnavailable ? (
              <div className="astrid-connection-notice" role="alert">
                <Icon name="warning" size={16} />
                <span className="astrid-connection-notice__title">{homeFailure.title}</span>
                <span className="astrid-connection-notice__message">{homeFailure.message}</span>
                {homeFailure.canRetry ? (
                  <Button size="sm" disabled={homeReadPending} onClick={refreshHome}>
                    {t("Try again")}
                  </Button>
                ) : null}
              </div>
            ) : null}

            <main
              ref={pageRef}
              className="astrid-page"
              tabIndex={-1}
              aria-label={pageName}
              aria-disabled={serverPageDisabled || undefined}
            >
              {/* Replay the enter transition when the visible page changes. */}
              <div
                key={pageKey}
                className="astrid-page__transition"
                {...(serverPageDisabled ? { inert: "" } : {})}
              >
                <ServerActionsDisabled.Provider value={serverPageDisabled}>
                  <CardFlagsContext.Provider value={cardFlags}>
                    <UpdateCardFlagsContext.Provider value={updateCardFlags}>
                      <YearNavigationContext.Provider value={yearNavigation}>
                        <RouteView
                          route={route}
                          setRoute={(next) => navigate(next)}
                          goBack={goBack}
                          clearSearch={clearSearch}
                          openSidebar={openSidebar}
                          openDownloadSettings={() => {
                            setSettingsSection("downloads");
                            setSettingsOpen(true);
                          }}
                          firstLibraryDestination={firstLibraryDestination}
                          home={home}
                          openTitle={openTitle}
                          openWrapped={openWrapped}
                          openCollection={openCollection}
                          openSection={openSection}
                          playCard={playCard}
                          removeFromContinueWatching={removeFromContinueWatching}
                          playFromBeginning={playFromBeginning}
                          toggleFavorite={toggleFavorite}
                          toggleWatchlist={toggleWatchlist}
                          onWatchlistChanged={watchlistChanged}
                          onFavoriteChanged={favoriteChanged}
                          onEditMetadata={editMetadataAction}
                          onMatch={matchItemAction}
                          onEditItemMetadata={editItemMetadataAction}
                          onMatchItem={matchItemByIDAction}
                          onRefreshMetadata={refreshMetadataAction}
                          onRefreshItemMetadata={refreshItemMetadataAction}
                          liveTV={{
                            hasChannels: hasLiveTV,
                            lineup: liveTVLineup.data,
                            rows: hasLiveTV ? liveTVRows.data : undefined,
                            refresh: liveTVRows.sync,
                            onOpenAdmin: actingAdmin ? openAdmin : undefined,
                          }}
                          removingIDs={removingIDs}
                          onTitleLoaded={setSidebarTitle}
                          onBackdrop={showBackdrop}
                          serverUnavailable={serverUnavailable}
                          search={{
                            query: searchLocation?.query ?? "",
                            scope: searchLocation?.scope ?? searchScope,
                            genre: route.kind === "search" ? route.genre : undefined,
                            onScopeChange: (scope) =>
                              submitSearch(searchLocation?.query ?? "", scope),
                            onGenreChange: setSearchGenre,
                            letter: route.kind === "search" ? route.letter : undefined,
                            onLetterChange: setSearchLetter,
                            onClearFilters: clearSearchFilters,
                          }}
                        />
                      </YearNavigationContext.Provider>
                    </UpdateCardFlagsContext.Provider>
                  </CardFlagsContext.Provider>
                </ServerActionsDisabled.Provider>
              </div>
            </main>
          </div>

          {settingsOpen ? (
            <SettingsOverlay
              serverUnavailable={serverUnavailable}
              initialSection={settingsSection}
              onClose={() => {
                setSettingsOpen(false);
                setSettingsSection(undefined);
              }}
            />
          ) : null}

          {confirmingSignOut ? (
            <ConfirmDialog
              title={t("Sign out?")}
              message={t("Are you sure you want to sign out of Astrid?")}
              icon="signOut"
              destructive
              confirmLabel={t("Sign out")}
              onCancel={() => setConfirmingSignOut(false)}
              onConfirm={() => {
                void bridge.send(Commands.signOut, {}).catch(() => {});
                setConfirmingSignOut(false);
              }}
            />
          ) : null}

          <DialogPresence>
            {route.kind === "collection" && route.edit ? (
              <CollectionDetailScreen
                collectionID={route.collectionID}
                source={route.source}
                title={route.title}
                onBack={() => navigate({ ...route, edit: false })}
                onDeleted={goBack}
              />
            ) : null}
          </DialogPresence>

          <DialogPresence>
            {matchingItemID ? (
              <MatchItemDialog
                itemID={matchingItemID}
                onClose={closeMatchDialog}
                onApplied={() => {
                  setMatchingItemID(undefined);
                  // Re-read the screen under the dialog (and Home's cards, through
                  // the shell's `useTitleChangeRefresh`) so every view shows the
                  // matched title's fresh facts.
                  window.dispatchEvent(
                    new CustomEvent("astrid:title-changed", { detail: { itemID: matchingItemID } }),
                  );
                }}
              />
            ) : null}
          </DialogPresence>

          <DialogPresence>
            {editingMetadataID ? (
              <MetadataEditDialog
                itemID={editingMetadataID}
                onClose={closeMetadataEditor}
                onRefresh={(title, mode) => itemRefresh.refresh(editingMetadataID, title, mode)}
                onMoved={setEditingMetadataID}
                onChanged={() => {
                  // Re-read the title page (and every screen showing the item) after
                  // a save so the view under the dialog shows the new metadata.
                  window.dispatchEvent(
                    new CustomEvent("astrid:title-changed", {
                      detail: { itemID: editingMetadataID },
                    }),
                  );
                }}
              />
            ) : null}
          </DialogPresence>

          {unwrapping ? (
            <WrappedTakeover
              year={unwrapping.year}
              origin={unwrapping.origin}
              onClose={closeWrapped}
            />
          ) : null}

          {splash !== "gone" && (
            <div
              className="astrid-splash"
              data-leaving={splash === "leaving" || undefined}
              role="status"
            >
              <AstridLogo />
            </div>
          )}
        </div>
      </AppearanceContext.Provider>
    </LibraryTermsProvider>
  );
}

/** Whether two routes are exactly the same route (same kind, ids and flags). */
export function sameRoute(a: Route, b: Route): boolean {
  if (a.kind !== b.kind) return false;
  // Walk the two routes as plain values, skipping the nested `from` chain
  // (which is not part of the route's identity): a fresh `from` object on each
  // navigation must not make a route look different.
  const equal = (left: unknown, right: unknown): boolean => {
    if (left === right) return true;
    if (typeof left !== "object" || typeof right !== "object" || left === null || right === null)
      return false;
    if (Array.isArray(left) !== Array.isArray(right)) return false;
    const keys = new Set([...Object.keys(left), ...Object.keys(right)]);
    keys.delete("from");
    keys.delete("sidebarTitle");
    keys.delete("inheritedSidebar");
    for (const key of keys) {
      if (!equal((left as Record<string, unknown>)[key], (right as Record<string, unknown>)[key]))
        return false;
    }
    return true;
  };
  return equal(a, b);
}

/**
 * What moving from `current` to `next` does to the route stack:
 * - `"none"` — the same route again.
 * - `"replace"` — the same page with changed state (the collection editor
 *   opening over the collection's page, or closing back to it) or a
 *   top-level section (peers are not a trail): the route swaps without a
 *   history entry.
 * - `"push"` — a different page: the current page goes on the back stack.
 */
export function routeChange(current: Route, next: Route): "none" | "replace" | "push" {
  if (routeKey(current) === routeKey(next)) {
    return sameRoute(current, next) ? "none" : "replace";
  }
  if (next.kind === "section") return "replace";
  // Typing in the search field (or changing its scope) refines the same
  // search page: the query replaces the route instead of pushing one
  // history entry per keystroke, so Back leaves search in one step.
  if (current.kind === "search" && next.kind === "search") return "replace";
  return "push";
}

/**
 * Where the toolbar's Back goes when the current route has its own notion of
 * back: the collection editor closes onto the collection's own page (the
 * view with the edit flag off), whatever page the editor was opened from,
 * rather than popping the history stack back to an origin page. `null` means
 * the ordinary history Back applies.
 */
export function backRoute(route: Route): Route | null {
  if (route.kind === "collection" && route.edit) {
    const { edit: _edit, ...rest } = route;
    return rest;
  }
  return null;
}

/**
 * Where the route goes when the search field is cleared: with an active query
 * (or facet), the search route resets in place to the empty query — the
 * viewer stays on the search page (the suggestions view) and the route keeps
 * its origin for a later close. With an already-empty query there is nothing
 * to clear, so the clear closes the search: back to the page it opened over,
 * or Home if it opened there.
 */
export function clearedSearchRoute(route: Route): Route {
  if (route.kind !== "search") return { kind: "section", sidebar: "home" };
  if (route.query.trim() === "") return route.from ?? { kind: "section", sidebar: "home" };
  return { kind: "search", query: "", scope: undefined, genre: route.genre, from: route.from };
}

/** Identifies a route for navigation and scroll restoration. */
export function routeKey(route: Route): string {
  switch (route.kind) {
    case "section":
      return `section:${route.sidebar}`;
    case "title":
      return `title:${route.itemID}`;
    case "person":
      return `person:${route.personID}`;
    case "search":
      return `search:${route.query}\u0000${route.scope ?? ""}`;
    case "browse":
      return `browse:${route.scope}:${route.libraryID ?? "-"}:${route.sectionID}`;
    case "collection":
      return `collection:${route.source}:${route.collectionID}`;
  }
}

function AccountProfilePhoto({
  id,
  name,
  photoURL,
  size,
}: {
  id?: string;
  name: string;
  photoURL?: string;
  size?: number;
}) {
  return (
    <span
      className="astrid-toolbar__photo"
      style={size ? { width: size, height: size, fontSize: Math.round(size * 0.42) } : undefined}
    >
      <ProfileImage id={id} url={photoURL} fallback={name.charAt(0).toUpperCase()} />
    </span>
  );
}

function RouteView({
  route,
  setRoute,
  goBack,
  clearSearch,
  openSidebar,
  openDownloadSettings,
  firstLibraryDestination,
  home,
  openTitle,
  openWrapped,
  openCollection,
  openSection,
  playCard,
  removeFromContinueWatching,
  playFromBeginning,
  toggleFavorite,
  toggleWatchlist,
  onWatchlistChanged,
  onFavoriteChanged,
  onEditMetadata,
  onMatch,
  onEditItemMetadata,
  onMatchItem,
  onRefreshMetadata,
  onRefreshItemMetadata,
  liveTV,
  removingIDs,
  onTitleLoaded,
  onBackdrop,
  serverUnavailable,
  search,
}: {
  route: Route;
  setRoute: (route: Route) => void;
  goBack: () => void;
  clearSearch: () => void;
  openSidebar: (id: SidebarId) => void;
  openDownloadSettings: () => void;
  firstLibraryDestination?: SidebarId;
  home: HomeScreenState;
  openTitle: (itemID: string) => void;
  /** Absent when the profile cannot open Silo Wrapped. */
  openWrapped?: (from: Element) => void;
  openCollection: (target: CollectionOpenTarget) => void;
  openSection: (location: {
    sectionID: string;
    scope: "home" | "library";
    libraryID?: string;
    title: string;
  }) => void;
  playCard: (card: CatalogCardPayload) => void;
  removeFromContinueWatching: (card: CatalogCardPayload) => void;
  playFromBeginning: (card: CatalogCardPayload) => void;
  /** Resolves true when the server confirmed the new flag value. */
  toggleFavorite: (card: CatalogCardPayload) => Promise<boolean>;
  /** Resolves true when the server confirmed the new flag value. */
  toggleWatchlist: (card: CatalogCardPayload) => Promise<boolean>;
  /** A watchlist write confirmed by the server: sync the shared card flags. */
  onWatchlistChanged?: (itemID: string, inWatchlist: boolean) => void;
  /** A favourites write confirmed by the server: sync the shared card flags. */
  onFavoriteChanged?: (itemID: string, isFavorite: boolean) => void;
  onEditMetadata?: (card: CatalogCardPayload) => void;
  onMatch?: (card: CatalogCardPayload) => void;
  onEditItemMetadata?: (itemID: string) => void;
  onMatchItem?: (itemID: string) => void;
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
  onRefreshItemMetadata?: (itemID: string, title: string) => void;
  liveTV: {
    hasChannels: boolean;
    lineup?: LiveTVLineup;
    rows?: LiveTVHomeRows;
    refresh: () => Promise<void>;
    onOpenAdmin?: () => void;
  };
  removingIDs: ReadonlySet<string>;
  onTitleLoaded: (title: SidebarTitle) => void;
  onBackdrop: (
    itemID: string,
    url: string | undefined,
    headerHeight: number | undefined,
    posterURL?: string,
  ) => void;
  /** Native connection availability, used to disable server-only play choices. */
  serverUnavailable: boolean;
  search: {
    query: string;
    scope?: SearchScope;
    /** The route's genre filter (survives opening a title and coming back). */
    genre?: string;
    onScopeChange: (scope: SearchScope) => void;
    onGenreChange: (genre: string | undefined) => void;
    /** The route's initial filter, kept the same way. */
    letter?: string;
    onLetterChange: (letter: string | undefined) => void;
    onClearFilters: () => void;
  };
}) {
  const browseLibraries = firstLibraryDestination
    ? () => openSidebar(firstLibraryDestination)
    : undefined;
  const openLiveTV = (filter: LiveTVFilter) =>
    setRoute({ kind: "section", sidebar: "liveTV", liveTVFilter: filter });
  switch (route.kind) {
    case "collection":
      // The collection's own page shows its titles. "Edit collection" opens
      // the editor sheet (same route, `edit` flag), which the shell draws so
      // that it can fade out over whichever page comes next.
      if (route.edit) return null;
      return (
        <CollectionViewScreen
          collectionID={route.collectionID}
          source={route.source}
          title={route.title}
          onBack={goBack}
          onEdit={() => setRoute({ ...route, edit: true })}
          onDeleted={goBack}
          openTitle={(itemID) => setRoute({ kind: "title", itemID, from: route })}
          playCard={playCard}
          playFromBeginning={playFromBeginning}
          toggleFavorite={toggleFavorite}
          toggleWatchlist={toggleWatchlist}
          onEditMetadata={onEditMetadata}
          onMatch={onMatch}
          onRefreshMetadata={onRefreshMetadata}
        />
      );
    case "title":
      return (
        <TitleDetailScreen
          itemID={route.itemID}
          expectedKind={route.sidebarTitle?.kind}
          openPerson={(personID, name) =>
            setRoute({ kind: "person", personID, name, ...detailOrigin(route, home.data) })
          }
          openTitle={(itemID) =>
            setRoute({ kind: "title", itemID, ...detailOrigin(route, home.data) })
          }
          onSelectGenre={(genre, kind) => {
            const next = filteredLibraryRoute(route, home.data, kind, genreFilter(genre));
            if (next) setRoute(next);
          }}
          openCollection={(target) => openCollection(target)}
          openCalendar={(target) =>
            setRoute({
              kind: "section",
              sidebar: "calendar",
              month: target.date.slice(0, 7),
              calendarTarget: target,
            })
          }
          onTitleLoaded={onTitleLoaded}
          onBackdrop={onBackdrop}
          playCard={playCard}
          playFromBeginning={playFromBeginning}
          toggleFavorite={toggleFavorite}
          toggleWatchlist={toggleWatchlist}
          onWatchlistChanged={onWatchlistChanged}
          onFavoriteChanged={onFavoriteChanged}
          onEditMetadata={onEditMetadata}
          onMatch={onMatch}
          onEditItemMetadata={onEditItemMetadata}
          onMatchItem={onMatchItem}
          onRefreshMetadata={onRefreshMetadata}
          onRefreshItemMetadata={onRefreshItemMetadata}
          onOpenDownloads={() => openSidebar("downloads")}
          serverUnavailable={serverUnavailable}
        />
      );
    case "person":
      return (
        <PersonScreen
          personID={route.personID}
          name={route.name}
          openTitle={(itemID) =>
            setRoute({ kind: "title", itemID, ...detailOrigin(route, home.data) })
          }
          onOpenHome={() => openSidebar("home")}
          playCard={playCard}
          playFromBeginning={playFromBeginning}
          toggleFavorite={toggleFavorite}
          toggleWatchlist={toggleWatchlist}
          onEditMetadata={onEditMetadata}
          onMatch={onMatch}
          onRefreshMetadata={onRefreshMetadata}
        />
      );
    case "search":
      return (
        <SearchScreen
          query={search.query}
          scope={search.scope}
          genre={search.genre}
          hasLiveTV={liveTV.hasChannels}
          onScopeChange={search.onScopeChange}
          onGenreChange={search.onGenreChange}
          letter={search.letter}
          onLetterChange={search.onLetterChange}
          onClearFilters={search.onClearFilters}
          onClearSearch={clearSearch}
          openTitle={openTitle}
          openPerson={(personID, name) =>
            setRoute({ kind: "person", personID, name, ...detailOrigin(route, home.data) })
          }
          playCard={playCard}
          onEditMetadata={onEditMetadata}
          onMatch={onMatch}
          onRefreshMetadata={onRefreshMetadata}
        />
      );
    case "browse":
      return (
        <SectionBrowserScreen
          location={route}
          openTitle={openTitle}
          playCard={playCard}
          playFromBeginning={playFromBeginning}
          toggleFavorite={toggleFavorite}
          toggleWatchlist={toggleWatchlist}
          onEditMetadata={onEditMetadata}
          onMatch={onMatch}
          onRefreshMetadata={onRefreshMetadata}
        />
      );
    case "section":
      switch (route.sidebar) {
        case "home":
          return (
            <HomeScreen
              home={home}
              openCollection={openCollection}
              openTitle={openTitle}
              openSection={openSection}
              playCard={playCard}
              removeFromContinueWatching={removeFromContinueWatching}
              playFromBeginning={playFromBeginning}
              toggleFavorite={toggleFavorite}
              toggleWatchlist={toggleWatchlist}
              onEditMetadata={onEditMetadata}
              onMatch={onMatch}
              onRefreshMetadata={onRefreshMetadata}
              removingIDs={removingIDs}
              liveTVRows={liveTV.rows}
              onRefreshLiveTV={liveTV.refresh}
              openLiveTV={openLiveTV}
            />
          );
        case "collections":
          return (
            <CollectionsScreen openCollection={openCollection} onChanged={() => home.reload()} />
          );
        case "forYou":
          return (
            <BrowseScreen
              kind="forYou"
              openTitle={openTitle}
              playCard={playCard}
              playFromBeginning={playFromBeginning}
              toggleFavorite={toggleFavorite}
              toggleWatchlist={toggleWatchlist}
              onEditMetadata={onEditMetadata}
              onMatch={onMatch}
              onRefreshMetadata={onRefreshMetadata}
              onBrowseLibraries={browseLibraries}
            />
          );
        case "watchlist":
          return (
            <BrowseScreen
              kind="watchlist"
              openTitle={openTitle}
              playCard={playCard}
              playFromBeginning={playFromBeginning}
              toggleFavorite={toggleFavorite}
              toggleWatchlist={toggleWatchlist}
              onEditMetadata={onEditMetadata}
              onMatch={onMatch}
              onRefreshMetadata={onRefreshMetadata}
              onBrowseLibraries={browseLibraries}
            />
          );
        case "favorites":
          return (
            <BrowseScreen
              kind="favorites"
              openTitle={openTitle}
              playCard={playCard}
              playFromBeginning={playFromBeginning}
              toggleFavorite={toggleFavorite}
              toggleWatchlist={toggleWatchlist}
              onEditMetadata={onEditMetadata}
              onMatch={onMatch}
              onRefreshMetadata={onRefreshMetadata}
              onBrowseLibraries={browseLibraries}
            />
          );
        case "calendar":
          return (
            <CalendarScreen
              libraries={home.data?.libraries ?? []}
              openTitle={openTitle}
              selected={route.month}
              library={route.libraryID}
              target={route.calendarTarget}
              onChange={(month, libraryID) =>
                setRoute({ ...route, month, libraryID, calendarTarget: undefined })
              }
              onTargetHandled={() => setRoute({ ...route, calendarTarget: undefined })}
            />
          );
        case "history":
          return (
            <BrowseScreen
              kind="history"
              onOpenWrapped={openWrapped}
              openTitle={openTitle}
              playCard={playCard}
              playFromBeginning={playFromBeginning}
              toggleFavorite={toggleFavorite}
              toggleWatchlist={toggleWatchlist}
              onEditMetadata={onEditMetadata}
              onMatch={onMatch}
              onRefreshMetadata={onRefreshMetadata}
              onBrowseLibraries={browseLibraries}
            />
          );
        case "liveTV":
          return (
            <LiveTVScreen
              filter={route.liveTVFilter}
              onFilterChange={(filter) => setRoute({ ...route, liveTVFilter: filter })}
              lineup={liveTV.lineup}
              openTitle={openTitle}
              onOpenAdmin={liveTV.onOpenAdmin}
            />
          );
        case "downloads":
          return (
            <DownloadsScreen
              openTitle={openTitle}
              onOpenSettings={openDownloadSettings}
              onBrowseLibraries={browseLibraries}
              serverUnavailable={serverUnavailable}
            />
          );
        default: {
          const libraryID = route.sidebar.replace("library:", "");
          return (
            <LibraryScreen
              libraryID={libraryID}
              libraryName={
                home.data?.libraries.find((candidate) => candidate.id === libraryID)?.name
              }
              libraryKind={
                home.data?.libraries.find((candidate) => candidate.id === libraryID)?.kind
              }
              tab={route.tab}
              onTabChange={(tab) => setRoute({ ...route, tab })}
              filters={route.filters}
              onFiltersChange={(filters) =>
                setRoute({ ...route, filters: normalizeLibraryFilters(filters) })
              }
              sort={route.sort}
              onSortChange={(sort) => setRoute({ ...route, sort: normalizeLibrarySort(sort) })}
              onOpenHome={() => openSidebar("home")}
              openCollection={openCollection}
              openTitle={openTitle}
              openSection={openSection}
              playCard={playCard}
              playFromBeginning={playFromBeginning}
              toggleFavorite={toggleFavorite}
              toggleWatchlist={toggleWatchlist}
              onEditMetadata={onEditMetadata}
              onMatch={onMatch}
              onRefreshMetadata={onRefreshMetadata}
            />
          );
        }
      }
  }
}

function FullScreenButton() {
  const bridge = useBridge();
  const { data, replace } = useCommandState<boolean>(Commands.getFullScreen);
  useBridgeEvent<boolean>(Events.fullScreenChanged, replace);
  const fullScreen = data === true;
  const label = fullScreen ? t("Exit Full Screen") : t("Enter Full Screen");

  return (
    <Tooltip label={label}>
      <button
        type="button"
        className="astrid-toolbar__fullscreen"
        aria-label={label}
        onClick={() => void bridge.send(Commands.toggleFullScreen, {}).catch(() => {})}
      >
        <Icon name={fullScreen ? "exitFullscreen" : "fullscreen"} size={24} />
      </button>
    </Tooltip>
  );
}
