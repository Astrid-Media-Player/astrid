// "Match…": the Silo-style Match Item dialog for curators. It reads the item
// and the scanner's hints (`metadata.load`), searches the providers with a
// title, year and any external provider IDs (`metadata.matchSearch`), shows
// the ranked candidates (poster, title, overview, score, sources), and applies
// the chosen one (`metadata.matchApply`). The same dark Settings-like surface
// as the metadata editor, scaled to a single dialog.
//
// Layout: the sheet keeps a fixed footprint inside the window. The header and
// footer stay put; the search form and the ranked results share a scrolling
// body with the results capped to the space left, so the Apply button in the
// footer is never pushed off the bottom however long the candidate list is.
//
// Outcome feedback: the dialog reports each search/apply outcome to the shell
// (`onOutcome`), which raises a toast that outlives the dialog closing.
import { Tooltip } from "../../components/common/Tooltip";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { Skeleton } from "../../components/common/Skeleton";
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { Commands } from "../../bridge/types";
import type { MetadataEditState, MetadataItemPayload } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { Icon } from "../../components/common/Icon";
import { Input } from "../../components/forms/Input";
import { StateView } from "../home/HomeScreen";
import { formatCount, t } from "../../i18n";

/** The outcome the dialog reports to the shell as a toast. */
export interface MatchOutcome {
  message: string;
  tone: "success" | "error";
}

/** Native error text for a rejected bridge call, bounded to a sentence. */
function bridgeErrorMessage(error: unknown, fallback: string): string {
  if (error && typeof error === "object" && "message" in error) {
    const message = String((error as { message: unknown }).message).trim();
    if (message.length > 0 && message.length <= 240) return message;
  }
  return fallback;
}

export function MatchItemDialog({
  itemID,
  onClose,
  onApplied,
  onOutcome,
}: {
  itemID: string;
  onClose: () => void;
  /** Called with the item's (possibly new) content ID after a match applied.
   * The shell stays on whatever page the dialog was opened over; a moved
   * identity is followed only if that item is the one the page shows. */
  onApplied?: (newItemID?: string) => void;
  /** Reports the outcome of a search or apply so the shell can toast it. */
  onOutcome?: (outcome: MatchOutcome) => void;
}) {
  const bridge = useBridge();
  const sheet = useRef<HTMLDivElement>(null);
  useFocusTrap(sheet);

  useLayoutEffect(() => {
    // The context menu restores focus to its trigger before opening Match.
    // Move focus into the dialog immediately, even while metadata loads.
    const previous = document.activeElement;
    sheet.current?.focus({ preventScroll: true });
    return () => {
      if (previous instanceof HTMLElement && previous.isConnected)
        previous.focus({ preventScroll: true });
    };
  }, []);

  const [state, setState] = useState<MetadataEditState | null>(null);
  const [loadFailed, setLoadFailed] = useState(false);
  const [selectedID, setSelectedID] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [open, setOpen] = useState(false);
  const [imdb, setImdb] = useState("");
  const [tmdb, setTmdb] = useState("");
  const [tvdb, setTvdb] = useState("");
  const [genericProvider, setGenericProvider] = useState("");
  const [genericValue, setGenericValue] = useState("");
  const [localError, setLocalError] = useState<string | undefined>(undefined);

  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => window.cancelAnimationFrame(frame);
  }, []);

  const adopt = useCallback((next: MetadataEditState) => {
    setState(next);
    setImdb(next.matchImdbID ?? "");
    setTmdb(next.matchTmdbID ?? "");
    setTvdb(next.matchTvdbID ?? "");
    const entries = Object.entries(next.matchProviderIDs ?? {});
    if (entries[0]) {
      setGenericProvider(entries[0][0]);
      setGenericValue(entries[0][1]);
    }
  }, []);

  useEffect(() => {
    let cancelled = false;
    setLoadFailed(false);
    bridge
      .send<MetadataEditState>(Commands.metadataLoad, { itemID, force: false })
      .then((next) => {
        if (!cancelled) adopt(next);
      })
      .catch((error: unknown) => {
        if (!cancelled) {
          setLoadFailed(true);
          setLocalError(bridgeErrorMessage(error, t("The metadata request failed.")));
        }
      });
    return () => {
      cancelled = true;
    };
  }, [bridge, itemID, adopt]);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (event.key === "Escape" && !busy) {
        event.stopPropagation();
        onClose();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [busy, onClose]);

  const item: MetadataItemPayload | undefined = state?.item;
  const isVideo = ["movie", "series", "season", "episode"].includes(item?.kind ?? "movie");
  const matchBusy = busy || state?.matchPhase === "searching" || state?.matchPhase === "applying";
  const matchPhase = state?.matchPhase ?? "idle";

  const search = () => {
    if (!state || matchBusy) return;
    setSelectedID(null);
    setLocalError(undefined);
    setBusy(true);
    const providerIDs: Record<string, string> = {};
    if (!isVideo && genericProvider.trim() && genericValue.trim()) {
      providerIDs[genericProvider.trim().toLowerCase()] = genericValue.trim();
    }
    bridge
      .send<MetadataEditState>(Commands.metadataMatchSearch, {
        itemID,
        title: state.matchQuery,
        year: state.matchYear.trim(),
        ...(isVideo && imdb.trim() ? { imdbID: imdb.trim() } : {}),
        ...(isVideo && tmdb.trim() ? { tmdbID: tmdb.trim() } : {}),
        ...(isVideo && tvdb.trim() ? { tvdbID: tvdb.trim() } : {}),
        ...(Object.keys(providerIDs).length > 0 ? { providerIDs } : {}),
      })
      .then((next) => {
        adopt(next);
        if (next.errorMessage) {
          setLocalError(next.errorMessage);
          onOutcome?.({ message: next.errorMessage, tone: "error" });
        }
        // A search that came back is shown in the dialog's results list; an
        // empty list is visible there too, so no toast is needed for it.
      })
      .catch((error: unknown) => {
        const message = bridgeErrorMessage(error, t("The metadata request failed."));
        setLocalError(message);
        onOutcome?.({ message, tone: "error" });
      })
      .finally(() => setBusy(false));
  };

  const apply = () => {
    const candidate = state?.matchResults?.candidates.find((entry) => entry.id === selectedID);
    if (!candidate || matchBusy) return;
    setLocalError(undefined);
    setBusy(true);
    bridge
      .send<MetadataEditState>(Commands.metadataMatchApply, {
        itemID,
        providerIDs: candidate.providerIDs,
      })
      .then((next) => {
        adopt(next);
        if (next.errorMessage) {
          setLocalError(next.errorMessage);
          onOutcome?.({ message: next.errorMessage, tone: "error" });
          return;
        }
        const newItemID =
          next.appliedContentID && next.appliedContentID !== itemID
            ? next.appliedContentID
            : undefined;
        onOutcome?.({
          message: t(newItemID ? "Your match has been applied." : "Match applied"),
          tone: "success",
        });
        // The match result is reported by the shell's toast; the editor's
        // persisted notice must not reappear the next time a dialog opens.
        void bridge.send(Commands.metadataNoticeClear, { itemID }).catch(() => {});
        onApplied?.(newItemID);
        onClose();
      })
      .catch((error: unknown) => {
        const message = bridgeErrorMessage(error, t("The metadata request failed."));
        setLocalError(message);
        onOutcome?.({ message, tone: "error" });
      })
      .finally(() => setBusy(false));
  };

  const setQuery = (value: string) =>
    setState((current) => (current ? { ...current, matchQuery: value } : current));
  const setYear = (value: string) =>
    setState((current) => (current ? { ...current, matchYear: value } : current));

  const loading = !state || state.loading === "loading" || state.loading === "idle";
  const failure = loadFailed || (state?.loading === "failed" && !item);
  const candidates = state?.matchResults?.candidates ?? [];
  const errorMessage = localError ?? state?.errorMessage;

  const dialog = (
    <div
      className="astrid-settings-overlay astrid-match-overlay"
      data-open={open || undefined}
      role="presentation"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget && !matchBusy) onClose();
      }}
    >
      <div
        ref={sheet}
        tabIndex={-1}
        className="astrid-settings astrid-match-sheet"
        role="dialog"
        aria-modal="true"
        aria-labelledby="astrid-match-dialog-title"
      >
        <Tooltip label={t("Close")}>
          <button
            type="button"
            className="astrid-settings__close"
            aria-label={t("Close")}
            onClick={onClose}
            disabled={matchBusy}
          >
            <Icon name="close" size={15} />
          </button>
        </Tooltip>
        <div className="astrid-match">
          <header className="astrid-match__header">
            <h2 id="astrid-match-dialog-title" className="astrid-match__title">
              {t("Match Item")}
            </h2>
            {item ? (
              <p className="astrid-match__current">
                <span className="astrid-match__current-title">{item.title}</span>
                {item.year ? (
                  <span className="astrid-match__current-year">({item.year})</span>
                ) : null}
                {item.kind ? (
                  <span className="astrid-match__kind">{kindLabel(item.kind)}</span>
                ) : null}
              </p>
            ) : null}
            {item ? <MatchFolders paths={item.folderPaths ?? []} /> : null}
          </header>

          {errorMessage ? (
            <div className="astrid-metadata-dialog__notice" data-tone="error" role="alert">
              <Icon name="warningCircle" size={15} />
              <span>{errorMessage}</span>
            </div>
          ) : null}

          <div className="astrid-match__body">
            {loading && !loadFailed ? (
              <div
                className="astrid-match__form"
                role="status"
                aria-busy="true"
                aria-label={t("Loading…")}
              >
                <div className="astrid-match__fields">
                  <Skeleton height={42} />
                  <Skeleton height={42} />
                </div>
                <Skeleton width={110} height={32} />
              </div>
            ) : failure ? (
              <p className="astrid-metadata-match__hint">
                {state?.failure?.message ?? errorMessage ?? t("The metadata request failed.")}
              </p>
            ) : state ? (
              <>
                <form
                  className="astrid-match__form"
                  noValidate
                  onSubmit={(event) => {
                    event.preventDefault();
                    search();
                  }}
                >
                  <div className="astrid-match__fields">
                    <Input
                      type="text"
                      label={t("Match title")}
                      placeholder={t("Title to search for")}
                      value={state.matchQuery}
                      onChange={(event) => setQuery(event.target.value)}
                    />
                    <Input
                      type="text"
                      inputMode="numeric"
                      label={t("Match year")}
                      placeholder={t("Year")}
                      value={state.matchYear}
                      onChange={(event) => setYear(event.target.value)}
                      className="astrid-match__fields__year"
                    />
                  </div>
                  {isVideo ? (
                    <div className="astrid-match__fields astrid-match__fields--ids">
                      <Input
                        type="text"
                        label={t("IMDb ID")}
                        placeholder={t("tt1234567")}
                        value={imdb}
                        onChange={(event) => setImdb(event.target.value)}
                      />
                      <Input
                        type="text"
                        label={t("TMDB ID")}
                        placeholder={t("12345")}
                        value={tmdb}
                        onChange={(event) => setTmdb(event.target.value)}
                      />
                      <Input
                        type="text"
                        label={t("TVDB ID")}
                        placeholder={t("12345")}
                        value={tvdb}
                        onChange={(event) => setTvdb(event.target.value)}
                      />
                    </div>
                  ) : (
                    <div className="astrid-match__fields">
                      <Input
                        type="text"
                        label={t("Provider")}
                        placeholder={t("isbn")}
                        value={genericProvider}
                        onChange={(event) => setGenericProvider(event.target.value)}
                      />
                      <Input
                        type="text"
                        label={t("Provider ID")}
                        placeholder={t("978…")}
                        value={genericValue}
                        onChange={(event) => setGenericValue(event.target.value)}
                      />
                    </div>
                  )}
                  <button
                    type="submit"
                    className="astrid-button"
                    data-variant="primary"
                    disabled={matchBusy}
                  >
                    <Icon name="search" size={16} />
                    {matchPhase === "searching" ? t("Searching…") : t("Search")}
                  </button>
                </form>

                <div className="astrid-match__results">
                  {state.matchResults ? (
                    candidates.length === 0 ? (
                      <StateView
                        compact
                        icon="search"
                        title={t(
                          "No provider matches were found. Try entering a different title or another year.",
                        )}
                        detail={t(
                          "Use the title that is listed by the providers, or leave the year blank to widen the search criteria.",
                        )}
                      />
                    ) : (
                      <>
                        {state.matchResults.truncated ? (
                          <p className="astrid-metadata-match__hint">
                            {t(
                              "More matches exist than are shown. Use a more specific title or year to narrow down the results.",
                            )}
                          </p>
                        ) : null}
                        <div
                          className="astrid-match__list"
                          role="listbox"
                          aria-label={t("Match results")}
                          tabIndex={0}
                        >
                          {candidates.map((candidate) => {
                            const selected = candidate.id === selectedID;
                            // Silo adds ranking points for matching evidence. Scores can exceed 100.
                            const score =
                              candidate.matchScore == null ? "" : formatCount(candidate.matchScore);
                            return (
                              <button
                                key={candidate.id}
                                type="button"
                                role="option"
                                aria-selected={selected}
                                className="astrid-match__candidate"
                                data-selected={selected || undefined}
                                onClick={() => setSelectedID(selected ? null : candidate.id)}
                              >
                                {candidate.imageURL ? (
                                  <ArtworkImage
                                    className="astrid-match__poster"
                                    src={candidate.imageURL}
                                    alt=""
                                    loading="lazy"
                                  />
                                ) : (
                                  <span className="astrid-match__poster astrid-match__poster--empty">
                                    {(candidate.title || "?").charAt(0).toUpperCase()}
                                  </span>
                                )}
                                <span className="astrid-match__candidate-body">
                                  <span className="astrid-match__candidate-title">
                                    <span>{candidate.title}</span>
                                    {candidate.year ? (
                                      <span className="astrid-match__year-tag">
                                        {candidate.year}
                                      </span>
                                    ) : null}
                                  </span>
                                  {candidate.originalTitle &&
                                  candidate.originalTitle !== candidate.title ? (
                                    <span className="astrid-match__original">
                                      {candidate.originalTitle}
                                    </span>
                                  ) : null}
                                  {candidate.overview ? (
                                    <span className="astrid-match__overview">
                                      {candidate.overview}
                                    </span>
                                  ) : null}
                                  <span className="astrid-match__meta">
                                    {candidate.sources.join(" · ")}
                                    {score ? ` · ${t("Match score {score}", { score })}` : ""}
                                  </span>
                                  {candidate.agreementHints.length > 0 ? (
                                    <span className="astrid-match__meta">
                                      {candidate.agreementHints.join(" · ")}
                                    </span>
                                  ) : null}
                                </span>
                              </button>
                            );
                          })}
                        </div>
                      </>
                    )
                  ) : (
                    <p className="astrid-metadata-match__hint">
                      {t("Search the providers and then choose the title this item should match.")}
                    </p>
                  )}
                </div>
              </>
            ) : null}
          </div>

          <footer className="astrid-match__footer">
            <button type="button" className="astrid-button" onClick={onClose} disabled={matchBusy}>
              {t("Cancel")}
            </button>
            <button
              type="button"
              className="astrid-button"
              data-variant="primary"
              disabled={!selectedID || matchBusy}
              onClick={apply}
            >
              {matchPhase === "applying" ? t("Applying…") : t("Apply")}
            </button>
          </footer>
        </div>
      </div>
    </div>
  );

  return createPortal(dialog, document.body);
}

/** The item's library folder(s) on disk, so the curator can tell which
 * folder the item came from while matching. Each path wraps at its separators
 * rather than being ellipsised, so the whole folder name stays readable. */
function MatchFolders({ paths }: { paths: string[] }) {
  if (paths.length === 0) {
    return (
      <div className="astrid-match__folders" data-empty>
        <span className="astrid-match__folders-label">{t("Folder")}</span>
        <span className="astrid-match__folder astrid-match__folder--empty">
          <Icon name="lock" size={13} />
          <span className="astrid-match__folder-path">
            {t("Folder path is unable to be shown right now.")}
          </span>
        </span>
      </div>
    );
  }
  const label = t(paths.length === 1 ? "Folder" : "Folders");
  return (
    <div className="astrid-match__folders">
      <span className="astrid-match__folders-label">{label}</span>
      <ul className="astrid-match__folder-list">
        {paths.map((path) => (
          <li key={path} className="astrid-match__folder">
            <Icon name="folder" size={14} />
            <span className="astrid-match__folder-path">{path}</span>
          </li>
        ))}
      </ul>
    </div>
  );
}

function kindLabel(kind: string): string {
  switch (kind) {
    case "movie":
      return t("Movie");
    case "series":
      return t("Series");
    case "season":
      return t("Season");
    case "episode":
      return t("Episode");
    default:
      return kind;
  }
}
