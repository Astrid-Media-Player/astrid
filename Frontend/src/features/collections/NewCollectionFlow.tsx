// The "New collection" flow, presented in the app's Settings-style sheet:
// a sidebar listing the three collection kinds (Manual, Smart, Synced list)
// beside the form for the chosen kind, with the sheet's grouped fields and
// footer action bar. Creating opens the new collection's editor.
import { commandFailure } from "../../components/forms/inputFailure";
import { capitalizeTerm, useLibraryTerms } from "../../libraryTerms";
import { Tabs } from "../../components/common/Tabs";
import { SearchInput } from "../../components/forms/SearchInput";
import { Notice } from "../../components/common/Notice";
import { showToast } from "../../components/common/toasts";
import { SheetHeader } from "../../components/common/SheetHeader";
import { useEffect, useRef, useState } from "react";
import { Commands } from "../../bridge/types";
import type {
  CollectionCapabilitiesPayload,
  CollectionDiscoveryState,
  CollectionPayload,
  CollectionSchemaPayload,
  CollectionTemplatePayload,
  MDBListAccountListPayload,
  MDBListListPayload,
  SmartQueryPayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { Input, Select, TextArea } from "../../components/forms/Input";
import { SwitchRow } from "../../components/common/SwitchRow";
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { t } from "../../i18n";
import { DisplayFilterEditor, SmartRulesEditor } from "./SmartRulesEditor";
import {
  CollectionField,
  CollectionFieldGroup,
  CollectionSheet,
  CollectionSheetContent,
  CollectionSheetFooter,
  CollectionSheetNav,
} from "./CollectionSheet";
import type { CollectionOpenTarget } from "./CollectionsScreen";
import { KIND_ICONS, type CollectionKind } from "./collectionKind";

export interface LibraryOption {
  id: string;
  name: string;
}

type Kind = CollectionKind;

/**
 * The "New collection" sheet: pick a kind in the sidebar (Manual, Smart or a
 * synced list), fill in the grouped fields, and Create. Opened from a
 * library's Collections tab, the new collection is listed in that tab and
 * scoped to the library.
 */
export function NewCollectionFlow({
  capabilities,
  libraries = [],
  libraryID,
  onClose,
  onCreated,
  onRefresh,
}: {
  capabilities?: CollectionCapabilitiesPayload;
  libraries?: LibraryOption[];
  /** When opened from a library's Collections tab: the new collection is
   *  listed in that tab (`include_in_server_collections`) and scoped to the
   *  library. */
  libraryID?: string;
  onClose: () => void;
  onCreated: (target: CollectionOpenTarget) => void;
  onRefresh: () => void;
}) {
  const bridge = useBridge();
  const [kind, setKind] = useState<Kind>("manual");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | undefined>(undefined);
  // Set once the viewer tries to create without a required value.
  const [missing, setMissing] = useState(false);
  const [schema, setSchema] = useState<CollectionSchemaPayload | undefined>(undefined);
  const [discovery, setDiscovery] = useState<CollectionDiscoveryState | undefined>(undefined);

  const [name, setName] = useState("");
  const [description, setDescription] = useState("");
  const [shared, setShared] = useState(false);
  const [includeInTab, setIncludeInTab] = useState(libraryID !== undefined);
  const [query, setQuery] = useState<SmartQueryPayload>({
    match: "all",
    groups: [],
    libraryIDs: [],
    mediaScope: "",
  });
  const [displayFilter, setDisplayFilter] = useState({ watched: "all", media: "all" });

  // Synced list fields.
  const [source, setSource] = useState<"mdblist" | "tmdb" | "tmdb_list">("mdblist");
  const [url, setUrl] = useState("");
  const [preset, setPreset] = useState("trending");
  const [chartMedia, setChartMedia] = useState("movie");
  const [timeWindow, setTimeWindow] = useState("week");
  const [limit, setLimit] = useState("");
  const [schedule, setSchedule] = useState("daily");
  const [posterURL, setPosterURL] = useState("");
  const [searchText, setSearchText] = useState("");

  // The smart query vocabulary is read lazily when the Smart form opens.
  useEffect(() => {
    if (kind !== "smart" || schema) return;
    let cancelled = false;
    bridge
      .send<CollectionSchemaPayload>(Commands.collectionsSchema, { source: "user" })
      .then((next) => {
        if (!cancelled) setSchema(next);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [bridge, kind, schema]);

  // The synced list picker reads templates and MDBList lists when it opens.
  useEffect(() => {
    if (kind !== "synced" || discovery) return;
    let cancelled = false;
    bridge
      .send<CollectionDiscoveryState>(Commands.collectionsDiscovery, {})
      .then((next) => {
        if (!cancelled) setDiscovery(next);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [bridge, kind, discovery]);

  const importSources = capabilities?.importSources ?? [];
  const canSynced = capabilities?.imports === true && importSources.length > 0;

  const searchTimer = useRef<number | undefined>(undefined);
  const searchMDB = (text: string) => {
    setSearchText(text);
    if (searchTimer.current !== undefined) window.clearTimeout(searchTimer.current);
    const trimmed = text.trim();
    if (!trimmed) {
      // Clearing the field clears the remote results; the local filter over
      // templates and the account's/top lists is instant either way.
      setDiscovery((current) => (current ? { ...current, searchResults: [] } : current));
      return;
    }
    if (capabilities?.mdblistSearch !== true) return;
    searchTimer.current = window.setTimeout(() => {
      void bridge
        .send<CollectionDiscoveryState>(Commands.collectionsMDBSearch, { query: trimmed })
        .then((next) => setDiscovery(next))
        .catch(() => {});
    }, 300);
  };

  useEffect(
    () => () => {
      if (searchTimer.current !== undefined) window.clearTimeout(searchTimer.current);
    },
    [],
  );

  const pickTemplate = (template: CollectionTemplatePayload) => {
    if (!name.trim()) setName(template.title);
    if (!description.trim()) setDescription(template.description);
    if (template.defaultLimit !== undefined) setLimit(String(template.defaultLimit));
    if (template.defaultSyncSchedule) setSchedule(normalizeSchedule(template.defaultSyncSchedule));
    if (template.posterPath) setPosterURL(template.posterPath);
    if (template.source === "mdblist" && template.mdblistURL) {
      setSource("mdblist");
      setUrl(template.mdblistURL);
    } else if (template.source === "tmdb_list" && template.tmdbListURL) {
      setSource("tmdb_list");
      setUrl(template.tmdbListURL);
    } else if (template.source === "tmdb" && template.tmdbPreset) {
      setSource("tmdb");
      setPreset(template.tmdbPreset);
      if (template.tmdbMediaType) setChartMedia(template.tmdbMediaType);
      if (template.tmdbTimeWindow) setTimeWindow(template.tmdbTimeWindow);
    }
  };

  const pickAccountList = (list: MDBListAccountListPayload) => {
    setSource("mdblist");
    setUrl(list.url);
    if (!name.trim()) setName(list.name);
  };

  const pickMDBList = (list: MDBListListPayload) => {
    setSource("mdblist");
    setUrl(list.url);
    if (!name.trim()) setName(list.name);
    if (!description.trim() && list.description) setDescription(list.description);
  };

  const createManualOrSmart = () => {
    if (reportMissing()) return;
    if (kind === "smart" && !query.groups.some((group) => group.rules.length > 0)) {
      setError(t("Add at least one complete rule before saving."));
      return;
    }
    // Opened from a library's Collections tab, the smart rules draw from that
    // library unless the person picked libraries themselves.
    const smartQuery =
      kind === "smart"
        ? libraryID && query.libraryIDs.length === 0
          ? { ...query, libraryIDs: [libraryID] }
          : query
        : { match: "all", groups: [], libraryIDs: [], mediaScope: "" };
    setBusy(true);
    setError(undefined);
    bridge
      .send<CollectionPayload>(Commands.collectionsCreate, {
        draft: {
          name: name.trim(),
          description,
          isShared: shared,
          includeInServerCollections: libraryID ? true : includeInTab,
          smartQuery,
          displayFilter,
          sortField: "",
          sortOrder: "",
          syncSchedule: "",
          maxItems: 0,
          sourceURL: "",
          collectionType: kind === "smart" ? "smart" : "manual",
        },
      })
      .then((created) => {
        showToast({
          message: t("“{name}” has been created.", { name: created.name }),
          tone: "success",
        });
        onRefresh();
        onCreated({ id: created.id, source: "user", title: created.name });
      })
      .catch((err) => {
        setError(commandFailure(err, t("Unable to create the collection")).message);
      })
      .finally(() => setBusy(false));
  };

  // Enter can submit a form whose Create button is still disabled.
  const nameError = missing && !name.trim() ? t("Enter a name for the collection.") : undefined;
  const urlError = missing && !url.trim() ? t("Enter the list's link.") : undefined;
  const reportMissing = () => {
    const incomplete = !canSubmit;
    setMissing(incomplete);
    return incomplete;
  };

  const createSynced = () => {
    if (reportMissing()) return;
    setBusy(true);
    setError(undefined);
    const payload: Record<string, unknown> = {
      source,
      title: name.trim(),
      description,
      isShared: shared,
      syncSchedule: schedule,
    };
    if (libraryID) payload.libraryIDs = [libraryID];
    if (limit.trim() !== "" && Number(limit) > 0) payload.limit = Number(limit);
    if (posterURL.trim()) payload.posterURL = posterURL.trim();
    if (source === "tmdb") {
      payload.preset = preset;
      payload.mediaType = chartMedia;
      if (preset === "trending") payload.timeWindow = timeWindow;
    } else {
      payload.url = url.trim();
    }
    bridge
      .send<CollectionPayload>(Commands.collectionsImport, payload)
      .then((created) => {
        showToast({
          message: t("“{name}” has been created.", { name: created.name }),
          tone: "success",
        });
        onRefresh();
        onCreated({ id: created.id, source: "user", title: created.name });
      })
      .catch((err) => {
        setError(commandFailure(err, t("Unable to create the collection")).message);
      })
      .finally(() => setBusy(false));
  };

  const kinds: { id: Kind; label: string; detail: string; disabled?: boolean }[] = [
    { id: "manual", label: t("Manual"), detail: t("Pick the titles yourself.") },
    {
      id: "smart",
      label: t("Smart"),
      detail: t("Titles that match your rules, such as a genre or rating."),
    },
    {
      id: "synced",
      label: t("Synced list"),
      detail: canSynced
        ? t("Follow an MDBList or TMDB list, or a TMDB chart.")
        : t("This account can't import collections."),
      disabled: !canSynced,
    },
  ];
  const activeKind = kinds.find((entry) => entry.id === kind) ?? kinds[0]!;
  const heading =
    kind === "manual"
      ? t("New manual collection")
      : kind === "smart"
        ? t("New smart collection")
        : t("New synced list");

  const create = () => (kind === "synced" ? createSynced() : createManualOrSmart());
  const canSubmit =
    kind === "synced"
      ? name.trim() !== "" && (source === "tmdb" || url.trim() !== "")
      : name.trim() !== "";

  return (
    <CollectionSheet
      title=""
      subtitle={libraryID ? libraries[0]?.name : undefined}
      onClose={onClose}
      dirty={
        name.trim() !== "" ||
        description.trim() !== "" ||
        url.trim() !== "" ||
        query.groups.length > 0
      }
      busy={busy}
      sidebar={
        <CollectionSheetNav
          items={kinds.map((entry) => ({
            id: entry.id,
            label: entry.label,
            icon: KIND_ICONS[entry.id],
            disabled: entry.disabled,
          }))}
          selectedID={kind}
          onSelect={(id) => {
            const next = kinds.find((entry) => entry.id === id);
            if (next && !next.disabled) {
              setError(undefined);
              setMissing(false);
              setKind(next.id);
            }
          }}
        />
      }
    >
      <CollectionSheetContent>
        <SheetHeader title={heading} description={activeKind.detail} />

        {error ? <Notice tone="error">{error}</Notice> : null}

        <form
          className="astrid-collection-form"
          onSubmit={(event) => {
            event.preventDefault();
            create();
          }}
        >
          <CollectionFieldGroup legend={t("About")}>
            <CollectionField full>
              <Input
                label={t("Name")}
                placeholder={t("e.g. Rainy days")}
                value={name}
                onChange={(event) => setName(event.target.value)}
                error={nameError}
                autoFocus
              />
            </CollectionField>
            <CollectionField full>
              <TextArea
                label={t("Description")}
                placeholder={t("What is this collection about?")}
                value={description}
                rows={2}
                onChange={(event) => setDescription(event.target.value)}
              />
            </CollectionField>
          </CollectionFieldGroup>

          {kind === "smart" ? (
            <CollectionFieldGroup legend={t("Rules")} wide>
              <SmartRulesEditor
                query={query}
                schema={schema}
                libraries={libraryID && libraries.length === 0 ? [] : libraries}
                onChange={setQuery}
              />
            </CollectionFieldGroup>
          ) : null}

          {kind === "synced" ? (
            <>
              <CollectionFieldGroup legend={t("Source")} wide>
                <SyncedSourceFields
                  source={source}
                  setSource={setSource}
                  importSources={importSources}
                  url={url}
                  setUrl={setUrl}
                  urlError={urlError}
                  preset={preset}
                  setPreset={setPreset}
                  chartMedia={chartMedia}
                  setChartMedia={setChartMedia}
                  timeWindow={timeWindow}
                  setTimeWindow={setTimeWindow}
                />
                {discovery ? (
                  <SyncedPicker
                    discovery={discovery}
                    searchText={searchText}
                    onSearch={searchMDB}
                    onPickTemplate={pickTemplate}
                    onPickAccountList={pickAccountList}
                    onPickMDBList={pickMDBList}
                  />
                ) : null}
              </CollectionFieldGroup>
              <CollectionFieldGroup legend={t("Sync")}>
                <CollectionField>
                  <Input
                    label={t("Maximum titles")}
                    hint={t("Enter 0 for the whole list.")}
                    inputMode="numeric"
                    value={limit}
                    onChange={(event) => setLimit(event.target.value.replace(/[^0-9]/g, ""))}
                  />
                </CollectionField>
                <CollectionField>
                  <Select
                    label={t("Schedule")}
                    value={schedule}
                    onChange={(event) => setSchedule(event.target.value)}
                  >
                    <option value="">{t("Manual Only")}</option>
                    <option value="daily">{t("Daily")}</option>
                    <option value="weekly">{t("Weekly")}</option>
                    <option value="monthly">{t("Monthly")}</option>
                  </Select>
                </CollectionField>
              </CollectionFieldGroup>
            </>
          ) : (
            <CollectionFieldGroup legend={t("Display")} wide>
              <DisplayFilterEditor
                filter={displayFilter}
                presets={
                  schema?.displayFilterPresets ??
                  capabilities?.displayFilterPresets ?? { watched: [], media: [] }
                }
                onChange={setDisplayFilter}
              />
            </CollectionFieldGroup>
          )}

          <CollectionFieldGroup legend={t("Visibility")} wide>
            {capabilities?.loginSharing ? (
              <SwitchRow
                title={t("Show to other profiles")}
                detail={t(
                  "Other profiles on this account can see it, but only you can make changes.",
                )}
                checked={shared}
                onChange={setShared}
              />
            ) : null}
            {kind !== "synced" ? (
              <SwitchRow
                title={t("Show in the library's Collections tab")}
                detail={t(
                  "Lists this collection alongside the server's collections for every profile that is able to see it.",
                )}
                checked={libraryID ? true : includeInTab}
                disabled={libraryID !== undefined}
                onChange={setIncludeInTab}
              />
            ) : null}
          </CollectionFieldGroup>
          <button type="submit" hidden aria-hidden="true" tabIndex={-1} />
        </form>
      </CollectionSheetContent>

      <CollectionSheetFooter>
        <span className="astrid-metadata-dialog__spacer" />
        <Button type="button" onClick={onClose} disabled={busy}>
          {t("Cancel")}
        </Button>
        <Button
          busyLabel={busy ? t("Creating…") : undefined}
          type="button"
          variant="primary"
          disabled={busy || !canSubmit}
          onClick={create}
        >
          {t("Create collection")}
        </Button>
      </CollectionSheetFooter>
    </CollectionSheet>
  );
}

/** The synced list's source choice: a link for MDBList / TMDB lists or the
 * chart picker for a TMDB preset. */
function SyncedSourceFields({
  source,
  setSource,
  importSources,
  url,
  setUrl,
  urlError,
  preset,
  setPreset,
  chartMedia,
  setChartMedia,
  timeWindow,
  setTimeWindow,
}: {
  source: "mdblist" | "tmdb" | "tmdb_list";
  setSource: (source: "mdblist" | "tmdb" | "tmdb_list") => void;
  importSources: string[];
  url: string;
  setUrl: (value: string) => void;
  urlError?: string;
  preset: string;
  setPreset: (value: string) => void;
  chartMedia: string;
  setChartMedia: (value: string) => void;
  timeWindow: string;
  setTimeWindow: (value: string) => void;
}) {
  const terms = useLibraryTerms();
  const tabs = [
    { id: "mdblist" as const, label: t("MDBList list") },
    { id: "tmdb" as const, label: t("TMDB chart") },
    { id: "tmdb_list" as const, label: t("TMDB list") },
  ].filter((tab) => importSources.includes(tab.id));

  return (
    <div className="astrid-collection-form__stack">
      {tabs.length > 1 ? (
        <SegmentedControl
          value={source}
          options={tabs.map((tab) => ({ value: tab.id, label: tab.label }))}
          onChange={(next) => setSource(next as "mdblist" | "tmdb" | "tmdb_list")}
          ariaLabel={t("Synced list")}
        />
      ) : null}
      {source === "tmdb" ? (
        <div className="astrid-collection-form__grid">
          <CollectionField>
            <Select
              label={t("Chart")}
              value={preset}
              onChange={(event) => setPreset(event.target.value)}
            >
              <option value="trending">{t("Trending")}</option>
              <option value="popular">{t("Popular")}</option>
              <option value="top_rated">{t("Top Rated")}</option>
              <option value="now_playing">{t("Now Playing")}</option>
              <option value="upcoming">{t("Upcoming")}</option>
              <option value="airing_today">{t("Airing Today")}</option>
              <option value="on_the_air">{t("On the Air")}</option>
            </Select>
          </CollectionField>
          <CollectionField>
            <span className="astrid-field__label">{t("Media")}</span>
            <SegmentedControl
              value={chartMedia}
              options={[
                { value: "movie", label: capitalizeTerm(terms.movies.plural) },
                { value: "tv", label: capitalizeTerm(terms.shows.plural) },
              ]}
              onChange={setChartMedia}
              ariaLabel={t("Media")}
            />
          </CollectionField>
          {preset === "trending" ? (
            <CollectionField>
              <span className="astrid-field__label">{t("Time window")}</span>
              <SegmentedControl
                value={timeWindow}
                options={[
                  { value: "day", label: t("Today") },
                  { value: "week", label: t("This week") },
                ]}
                onChange={setTimeWindow}
                ariaLabel={t("Time window")}
              />
            </CollectionField>
          ) : null}
        </div>
      ) : (
        <Input
          label={t("List link")}
          placeholder={t("Paste the list's link")}
          value={url}
          onChange={(event) => setUrl(event.target.value)}
          error={urlError}
          spellCheck={false}
        />
      )}
    </div>
  );
}

type PickerTab = "templates" | "account" | "popular" | "results";

/**
 * The synced-list picker: a compact, scrollable panel of ready-made lists —
 * curated templates, the profile's own MDBList lists, MDBList's popular
 * lists and MDBList search results — filtered by the search box.
 */
function SyncedPicker({
  discovery,
  searchText,
  onSearch,
  onPickTemplate,
  onPickAccountList,
  onPickMDBList,
}: {
  discovery: CollectionDiscoveryState;
  searchText: string;
  onSearch: (text: string) => void;
  onPickTemplate: (template: CollectionTemplatePayload) => void;
  onPickAccountList: (list: MDBListAccountListPayload) => void;
  onPickMDBList: (list: MDBListListPayload) => void;
}) {
  const query = searchText.trim().toLowerCase();
  const matches = (...values: (string | undefined)[]) =>
    !query || values.some((value) => (value ?? "").toLowerCase().includes(query));
  const templates = discovery.templates.filter((template) =>
    matches(template.title, template.description, template.category),
  );
  const accountLists = discovery.accountLists.filter((list) => matches(list.name));
  const topLists = discovery.topLists.filter((list) =>
    matches(list.name, list.userName, list.description),
  );
  const remoteResults = query
    ? discovery.searchResults.filter((list) => matches(list.name, list.userName, list.description))
    : [];

  const tabs: { id: PickerTab; label: string; count: number }[] = [];
  if (templates.length > 0 || (discovery.templates.length > 0 && !query)) {
    tabs.push({ id: "templates", label: t("Templates"), count: templates.length });
  }
  if (accountLists.length > 0 || (discovery.accountLists.length > 0 && !query)) {
    tabs.push({ id: "account", label: t("Your MDBList lists"), count: accountLists.length });
  }
  if (topLists.length > 0 || (discovery.topLists.length > 0 && !query)) {
    tabs.push({ id: "popular", label: t("Popular on MDBList"), count: topLists.length });
  }
  if (remoteResults.length > 0 || discovery.isSearching) {
    tabs.push({ id: "results", label: t("Search results"), count: remoteResults.length });
  }
  const [tab, setTab] = useState<PickerTab>("templates");
  // Keep the selected tab valid as the search filters tabs away.
  const activeTab: PickerTab = tabs.some((option) => option.id === tab)
    ? tab
    : (tabs[0]?.id ?? "templates");
  useEffect(() => {
    if (tabs.length > 0 && !tabs.some((option) => option.id === tab)) setTab(tabs[0]!.id);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [tabs.map((option) => option.id).join(",")]);
  if (tabs.length === 0) {
    return null;
  }

  const row = (
    key: string,
    title: string,
    meta: string | undefined,
    onPick: () => void,
    badge?: string,
  ) => (
    <li key={key}>
      <button type="button" className="astrid-synced-picker__row" onClick={onPick}>
        <span className="astrid-synced-picker__glyph" aria-hidden="true">
          <Icon name="refresh" size={13} />
        </span>
        <span className="astrid-synced-picker__copy">
          <strong>{title}</strong>
          {meta ? <small>{meta}</small> : null}
        </span>
        {badge ? <span className="astrid-synced-picker__badge">{badge}</span> : null}
      </button>
    </li>
  );

  let body: React.ReactNode = null;
  if (activeTab === "results") {
    body =
      discovery.isSearching && remoteResults.length === 0 ? (
        <p className="astrid-synced-picker__empty" role="status">
          {t("Searching MDBList…")}
        </p>
      ) : (
        <ul className="astrid-synced-picker__list">
          {remoteResults.map((list) =>
            row(list.id || list.url, list.name, list.description || list.userName, () =>
              onPickMDBList(list),
            ),
          )}
        </ul>
      );
  } else if (activeTab === "templates") {
    body = (
      <ul className="astrid-synced-picker__list">
        {templates.map((template) =>
          row(template.id, template.title, template.description, () => onPickTemplate(template)),
        )}
      </ul>
    );
  } else if (activeTab === "account") {
    body = (
      <ul className="astrid-synced-picker__list">
        {accountLists.map((list) =>
          row(
            list.url,
            list.name,
            t("{count} titles", { count: list.itemCount }),
            () => onPickAccountList(list),
            list.isPrivate ? t("Private") : undefined,
          ),
        )}
      </ul>
    );
  } else if (activeTab === "popular") {
    body = (
      <ul className="astrid-synced-picker__list">
        {topLists.map((list) =>
          row(list.id || list.url, list.name, list.description || list.userName, () =>
            onPickMDBList(list),
          ),
        )}
      </ul>
    );
  }

  const noMatches = tabs.length === 0 && query !== "" && !discovery.isSearching;

  return (
    <div className="astrid-synced-picker">
      <div className="astrid-synced-picker__bar">
        {tabs.length > 1 ? (
          <Tabs
            ariaLabel={t("Browse lists to follow")}
            items={tabs}
            value={activeTab}
            onChange={setTab}
          />
        ) : (
          <span className="astrid-synced-picker__heading">{tabs[0]?.label}</span>
        )}
        <SearchInput
          size="sm"
          className="astrid-synced-picker__search"
          label={t("Search MDBList lists")}
          value={searchText}
          onChange={onSearch}
        />
      </div>
      {noMatches ? (
        <p className="astrid-synced-picker__empty">{t("No lists match your search.")}</p>
      ) : (
        body
      )}
    </div>
  );
}

function normalizeSchedule(value: string): string {
  const normalized = value.trim().toLowerCase();
  if (normalized === "daily" || normalized === "weekly" || normalized === "monthly")
    return normalized;
  return "daily";
}

export type { MDBListAccountListPayload, MDBListListPayload };
