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
import { kindName, useLibraryTerms } from "../../libraryTerms";
import { Notice } from "../../components/common/Notice";
import { showToast } from "../../components/common/toasts";
import { Button } from "../../components/common/Button";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { PosterFallback } from "../../components/media/PosterFallback";
import { Skeleton } from "../../components/common/Skeleton";
import { useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { useDialogTransition } from "../../hooks/useDialogTransition";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { Commands } from "../../bridge/types";
import type {
  MatchCandidatePayload,
  MetadataEditState,
  MetadataItemPayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { errorMessage } from "../../bridge/client";
import { Icon } from "../../components/common/Icon";
import { Input } from "../../components/forms/Input";
import { StateView } from "../../components/common/StateView";
import { formatCount, t } from "../../i18n";

export function MatchItemDialog({
  itemID,
  onClose,
  onApplied,
}: {
  itemID: string;
  onClose: () => void;
  /** Called with the item's (possibly new) content ID after a match applied.
   * The shell stays on whatever page the dialog was opened over; a moved
   * identity is followed only if that item is the one the page shows. */
  onApplied?: (newItemID?: string) => void;
}) {
  const bridge = useBridge();
  const terms = useLibraryTerms();
  const sheet = useRef<HTMLDivElement>(null);
  useFocusTrap(sheet);

  const [state, setState] = useState<MetadataEditState | null>(null);
  const [loadFailed, setLoadFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const [selectedID, setSelectedID] = useState<string | null>(null);
  const [pending, setPending] = useState<"searching" | "applying">();
  const busy = pending !== undefined;
  const { closing, transition } = useDialogTransition();
  const [imdb, setImdb] = useState("");
  const [tmdb, setTmdb] = useState("");
  const [tvdb, setTvdb] = useState("");
  const [genericProvider, setGenericProvider] = useState("");
  const [genericValue, setGenericValue] = useState("");
  const [localError, setLocalError] = useState<string | undefined>(undefined);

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
    setLocalError(undefined);
    bridge
      .send<MetadataEditState>(Commands.metadataLoad, { itemID })
      .then((next) => {
        if (!cancelled) adopt(next);
      })
      .catch((error: unknown) => {
        if (!cancelled) {
          setLoadFailed(true);
          setLocalError(errorMessage(error, t("That request failed. Try again.")));
        }
      });
    return () => {
      cancelled = true;
    };
  }, [bridge, itemID, adopt, attempt]);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (event.key === "Escape" && !busy && !closing) {
        event.stopPropagation();
        onClose();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [busy, closing, onClose]);

  const item: MetadataItemPayload | undefined = state?.item;
  const isVideo = ["movie", "series", "season", "episode"].includes(item?.kind ?? "movie");
  const matchBusy = busy || state?.matchPhase === "searching" || state?.matchPhase === "applying";
  const matchPhase = pending ?? state?.matchPhase ?? "idle";

  const search = () => {
    if (!state || matchBusy) return;
    setSelectedID(null);
    setLocalError(undefined);
    setPending("searching");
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
        }
        // A search that came back is shown in the dialog's results list; an
        // empty list is visible there too, so no toast is needed for it.
      })
      .catch((error: unknown) => {
        const message = errorMessage(error, t("That request failed. Try again."));
        setLocalError(message);
      })
      .finally(() => setPending(undefined));
  };

  const apply = () => {
    const candidate = state?.matchResults?.candidates.find((entry) => entry.id === selectedID);
    if (!candidate || matchBusy) return;
    setLocalError(undefined);
    setPending("applying");
    bridge
      .send<MetadataEditState>(Commands.metadataMatchApply, {
        itemID,
        providerIDs: candidate.providerIDs,
      })
      .then((next) => {
        adopt(next);
        if (next.errorMessage) {
          setLocalError(next.errorMessage);
          return;
        }
        const newItemID =
          next.appliedContentID && next.appliedContentID !== itemID
            ? next.appliedContentID
            : undefined;
        showToast({
          message: t("“{title}” has been matched to “{match}”.", {
            title: item?.title ?? state?.matchQuery ?? t("this title"),
            match: candidate.year ? `${candidate.title} (${candidate.year})` : candidate.title,
          }),
          tone: "success",
        });
        // The match result is reported by the toast; the editor's
        // persisted notice must not reappear the next time a dialog opens.
        void bridge.send(Commands.metadataNoticeClear, { itemID }).catch(() => {});
        onApplied?.(newItemID);
        onClose();
      })
      .catch((error: unknown) => {
        const message = errorMessage(error, t("That request failed. Try again."));
        setLocalError(message);
      })
      .finally(() => setPending(undefined));
  };

  const setQuery = (value: string) =>
    setState((current) => (current ? { ...current, matchQuery: value } : current));
  const setYear = (value: string) =>
    setState((current) => (current ? { ...current, matchYear: value } : current));

  const loading = !state || state.loading === "loading" || state.loading === "idle";
  const failure = loadFailed || (state?.loading === "failed" && !item);
  const candidates = state?.matchResults?.candidates ?? [];
  const shownError = localError ?? state?.errorMessage;

  const dialog = (
    <div
      className="astrid-settings-overlay astrid-match-overlay"
      {...transition}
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
        <button
          type="button"
          className="astrid-settings__close"
          aria-label={t("Close")}
          onClick={onClose}
          disabled={matchBusy}
        >
          <Icon name="close" size={15} />
        </button>
        <div className="astrid-match">
          <div className="astrid-match__header">
            <h2 id="astrid-match-dialog-title" className="astrid-match__title">
              {t("Fix match")}
            </h2>
            {item ? (
              <p className="astrid-match__current">
                <span className="astrid-match__current-title">{item.title}</span>
                {item.year ? (
                  <span className="astrid-match__current-year">({item.year})</span>
                ) : null}
                {item.kind ? (
                  <span className="astrid-match__kind">{kindName(item.kind, terms)}</span>
                ) : null}
              </p>
            ) : null}
            {item ? <MatchFolders paths={item.folderPaths ?? []} /> : null}
          </div>

          {shownError && !failure ? <Notice tone="error">{shownError}</Notice> : null}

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
              <StateView
                compact
                icon="warningCircle"
                title={t("Unable to load this title")}
                detail={state?.failure?.message ?? shownError}
                retry={() => setAttempt((count) => count + 1)}
              />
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
                      label={t("Title")}
                      placeholder={t("Title to search for")}
                      value={state.matchQuery}
                      onChange={(event) => setQuery(event.target.value)}
                    />
                    <Input
                      type="text"
                      inputMode="numeric"
                      label={t("Year")}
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
                  <Button
                    busyLabel={matchPhase === "searching" ? t("Searching…") : undefined}
                    type="submit"
                    variant="primary"
                    disabled={matchBusy}
                  >
                    <Icon name="search" size={16} />
                    {t("Search")}
                  </Button>
                </form>

                <div className="astrid-match__results">
                  {state.matchResults ? (
                    candidates.length === 0 ? (
                      <StateView
                        compact
                        icon="search"
                        title={t("No matches found")}
                        detail={t(
                          "Try a different title, or leave the year blank to widen the search.",
                        )}
                      />
                    ) : (
                      <>
                        <span role="status" className="astrid-visually-hidden">
                          {t(candidates.length === 1 ? "1 result" : "{count} results", {
                            count: candidates.length,
                          })}
                        </span>
                        {state.matchResults.truncated ? (
                          <p className="astrid-metadata-match__hint">
                            {t(
                              "More matches exist than are shown. Use a more specific title or year to narrow down the results.",
                            )}
                          </p>
                        ) : null}
                        <div
                          className="astrid-match__list"
                          role="group"
                          aria-label={t("Match results")}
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
                                aria-pressed={selected}
                                className="astrid-match__candidate"
                                data-selected={selected || undefined}
                                onClick={() => setSelectedID(selected ? null : candidate.id)}
                              >
                                <MatchCandidatePoster
                                  key={JSON.stringify([itemID, candidate.imageURL])}
                                  candidate={candidate}
                                  itemID={itemID}
                                />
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
                      {t("Search for the correct title, then choose it from the results.")}
                    </p>
                  )}
                </div>
              </>
            ) : null}
          </div>

          <div className="astrid-match__footer">
            <Button type="button" onClick={onClose} disabled={matchBusy}>
              {t("Cancel")}
            </Button>
            <Button
              busyLabel={matchPhase === "applying" ? t("Applying…") : undefined}
              type="button"
              variant="primary"
              disabled={!selectedID || matchBusy}
              onClick={apply}
            >
              {t("Apply")}
            </Button>
          </div>
        </div>
      </div>
    </div>
  );

  return createPortal(dialog, document.body);
}

function MatchCandidatePoster({
  candidate,
  itemID,
}: {
  candidate: MatchCandidatePayload;
  itemID: string;
}) {
  const [status, setStatus] = useState<"loading" | "loaded" | "failed">("loading");
  // Swift resolves relative references before sending candidates. Only request
  // resolved web URLs and allow inline image previews through the same renderer.
  const url = candidate.imageURL?.trim() ?? "";
  const src =
    /^data:image\//i.test(url) || (/^https?:\/\/[^/?#\s]/i.test(url) && URL.canParse(url))
      ? url
      : undefined;

  return (
    <span
      className="astrid-match__poster"
      aria-hidden="true"
      data-loaded={status === "loaded" || undefined}
    >
      <PosterFallback title={candidate.title || "?"} />
      {src && status !== "failed" ? (
        <ArtworkImage
          src={src}
          kind="poster"
          mediaID={itemID}
          loading="lazy"
          draggable={false}
          onLoad={() => setStatus("loaded")}
          onError={() => setStatus("failed")}
        />
      ) : null}
    </span>
  );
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
            {t("The folder can't be shown right now.")}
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
