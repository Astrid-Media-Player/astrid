// Media requests: ask for a title the library does not have, and see what
// became of earlier requests.
import { useLibraryTerms } from "../../libraryTerms";
import { useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type { MediaRequestPayload, RequestableTitle } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { DialogFrame } from "../../components/common/DialogFrame";
import { Notice } from "../../components/common/Notice";
import { SkeletonText } from "../../components/common/Skeleton";
import { useCommandState } from "../../hooks/useCommandState";
import { t } from "../../i18n";

export function requestStateLabel(state: string): string {
  switch (state) {
    case "pending":
      return t("Waiting for approval");
    case "approved":
      return t("Approved");
    case "processing":
      return t("On its way");
    case "partially_available":
      return t("Partly available");
    case "available":
      return t("Available");
    case "declined":
      return t("Declined");
    case "cancelled":
      return t("Cancelled");
    case "failed":
      return t("Failed");
    default:
      return state;
  }
}

const heading = ({ title, year }: { title: string; year?: number }) =>
  year ? `${title} (${year})` : title;

export function RequestsDialog({
  onClose,
  openTitle,
}: {
  onClose: () => void;
  openTitle: (itemID: string) => void;
}) {
  const bridge = useBridge();
  const terms = useLibraryTerms();
  const findLabel = t("Find {movies} or {shows} to request", {
    movies: terms.movies.plural,
    shows: terms.shows.plural,
  });
  const mine = useCommandState<MediaRequestPayload[]>(Commands.personalRequests, {});
  const [query, setQuery] = useState("");
  const [found, setFound] = useState<RequestableTitle[]>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string>();

  const run = async (work: () => Promise<void>) => {
    if (busy) return;
    setBusy(true);
    setError(undefined);
    try {
      await work();
    } catch (reason) {
      setError(
        (reason as { message?: string } | undefined)?.message ??
          t("That request failed. Try again."),
      );
    } finally {
      setBusy(false);
    }
  };
  const search = () =>
    bridge
      .send<RequestableTitle[]>(Commands.personalRequestsSearch, { query: query.trim() })
      .then(setFound);
  const open = (itemID: string) => {
    onClose();
    openTitle(itemID);
  };

  return (
    <DialogFrame
      className="astrid-edit-profile astrid-requests"
      titleID="astrid-requests-title"
      busy={busy}
      onCancel={onClose}
    >
      <h2 id="astrid-requests-title" className="astrid-confirm__title">
        {t("Requests")}
      </h2>
      <form
        className="astrid-requests__search"
        role="search"
        onSubmit={(event) => {
          event.preventDefault();
          if (query.trim()) void run(search);
        }}
      >
        <input
          className="astrid-input"
          type="search"
          aria-label={findLabel}
          placeholder={findLabel}
          value={query}
          maxLength={200}
          onChange={(event) => setQuery(event.target.value)}
        />
        <Button type="submit" variant="primary" disabled={busy || !query.trim()}>
          {t("Search")}
        </Button>
      </form>
      {error ? <Notice tone="error">{error}</Notice> : null}
      {found ? (
        <ul className="astrid-requests__list" aria-label={t("Search results")}>
          {found.length === 0 ? <li>{t("No matches. Try a different title.")}</li> : null}
          {found.map((title) => (
            <li key={`${title.mediaType}:${title.tmdbID}`}>
              <div>
                <strong>{heading(title)}</strong>
                <p>{title.overview}</p>
              </div>
              {title.itemID ? (
                <Button
                  type="button"
                  size="sm"
                  aria-label={t("Open {title}", { title: title.title })}
                  onClick={() => open(title.itemID as string)}
                >
                  {t("Open")}
                </Button>
              ) : title.requestable ? (
                <Button
                  type="button"
                  size="sm"
                  variant="primary"
                  disabled={busy}
                  aria-label={t("Request {title}", { title: title.title })}
                  onClick={() =>
                    void run(async () => {
                      await bridge.send(Commands.personalRequestCreate, {
                        mediaType: title.mediaType,
                        tmdbID: title.tmdbID,
                        title: title.title,
                        ...(title.year ? { year: title.year } : {}),
                      });
                      await Promise.all([search(), mine.sync()]);
                    })
                  }
                >
                  {t("Request")}
                </Button>
              ) : (
                <span>{title.requested ? t("Requested") : t("Not available to request")}</span>
              )}
            </li>
          ))}
        </ul>
      ) : null}
      <h3>{t("Your requests")}</h3>
      <ul className="astrid-requests__list" aria-label={t("Your requests")}>
        {mine.data?.length === 0 ? <li>{t("Nothing requested yet.")}</li> : null}
        {!mine.data && !mine.error ? (
          <li role="status" aria-label={t("Loading…")}>
            <SkeletonText lines={2} />
          </li>
        ) : null}
        {mine.error ? (
          <li>
            <Notice
              tone="error"
              action={
                <Button type="button" size="sm" onClick={() => void mine.reload()}>
                  {t("Try again")}
                </Button>
              }
            >
              {mine.error.message}
            </Notice>
          </li>
        ) : null}
        {mine.data?.map((request) => (
          <li key={request.id}>
            <div>
              <strong>{heading(request)}</strong>
              <p>
                {[requestStateLabel(request.state), request.reason].filter(Boolean).join(" · ")}
              </p>
            </div>
            {request.itemID ? (
              <Button
                type="button"
                size="sm"
                aria-label={t("Open {title}", { title: request.title })}
                onClick={() => open(request.itemID as string)}
              >
                {t("Open")}
              </Button>
            ) : request.state === "pending" ? (
              <Button
                type="button"
                size="sm"
                variant="subtle"
                disabled={busy}
                aria-label={t("Cancel request for {title}", { title: request.title })}
                onClick={() =>
                  void run(async () => {
                    await bridge.send(Commands.personalRequestCancel, { id: request.id });
                    await mine.sync();
                  })
                }
              >
                {t("Cancel request")}
              </Button>
            ) : null}
          </li>
        ))}
      </ul>
      <Button type="button" onClick={onClose}>
        {t("Done")}
      </Button>
    </DialogFrame>
  );
}
