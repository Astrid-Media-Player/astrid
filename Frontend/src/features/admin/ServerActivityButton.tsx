import { Button } from "../../components/common/Button";
import { useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Commands, Events } from "../../bridge/types";
import type { AdminActivityState } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import { Skeleton } from "../../components/common/Skeleton";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useArtworkImage } from "../../components/media/ArtworkUpdates";
import { t } from "../../i18n";

/** Poll cadence. Silo's events announce changes while they arrive, so the
 * timer only covers a lost one. Without them it is quicker while activity is
 * happening or the popover is open, and slower when quiet. */
const LIVE_INTERVAL_MS = 120_000;
const ACTIVE_INTERVAL_MS = 10_000;
const QUIET_INTERVAL_MS = 30_000;
const FAILED_INTERVAL_MS = 60_000;

/** Gap between the trigger and the popover underneath it. */
const POPOVER_GAP_PX = 6;

/** A stream row's leading art: a small poster when the detailed session row
 * carries one, otherwise the play/pause glyph. */
function StreamArtwork({ stream }: { stream: AdminActivityState["streams"][number] }) {
  const poster = useArtworkImage(stream.itemID, "poster", stream.posterURL);
  const token = poster.src !== undefined ? `${poster.key ?? ""}\u0000${poster.src}` : undefined;
  const [loadedToken, setLoadedToken] = useState<string>();
  const [failedToken, setFailedToken] = useState<string>();
  const src = token !== undefined && token !== failedToken ? poster.src : undefined;
  if (src && token) {
    return (
      <span className="astrid-activity-row__poster" aria-hidden="true">
        {loadedToken === token ? null : (
          <Skeleton
            width="100%"
            height="100%"
            radius={0}
            className="astrid-activity-row__poster-skeleton"
          />
        )}
        <ArtworkImage
          src={src}
          imageKey={poster.key}
          kind="poster"
          mediaID={stream.itemID}
          alt=""
          loading="lazy"
          draggable={false}
          onLoad={() => setLoadedToken(token)}
          onError={() => setFailedToken(token)}
        />
      </span>
    );
  }
  return (
    <Icon
      name={stream.isPaused ? "pause" : "play"}
      size={13}
      className="astrid-activity-row__icon"
    />
  );
}

/**
 * The acting administrator's server activity button: a pulse with a count
 * pill when streams are happening or jobs are running. Clicking it opens a
 * compact popover with what is playing and what is working.
 *
 * Rendered only by a caller that has checked `isActingAdmin` (the admin role
 * on the household's primary profile). If the server still answers
 * `available: false` — it no longer treats this profile as the acting
 * administrator — the control hides itself and stops polling rather than
 * showing an empty dialog.
 */
export function ServerActivityButton({ openTitle }: { openTitle: (itemID: string) => void }) {
  const bridge = useBridge();
  const [state, setState] = useState<AdminActivityState | null>(null);
  const [open, setOpen] = useState(false);
  const [anchor, setAnchor] = useState<{ top: number; right: number } | null>(null);
  const triggerRef = useRef<HTMLDivElement>(null);
  const popoverRef = useRef<HTMLDivElement>(null);
  const polling = useRef<{ open: boolean } | null>(null);
  // Reads now, instead of when the timer is next due.
  const readNow = useRef<() => void>(() => {});
  const latest = useRef<AdminActivityState | null>(null);
  // The server answered `available: false`: this profile is not the acting
  // administrator, so the control leaves the toolbar.
  const unavailable = useRef(false);

  const refresh = useCallback(async () => {
    if (polling.current?.open === open) return;
    const request = { open };
    polling.current = request;
    try {
      const next = await bridge.send<AdminActivityState>(Commands.adminActivity, {
        includeSessions: open,
      });
      if (polling.current !== request) return;
      unavailable.current = next.available === false;
      latest.current = next;
      setState(next);
    } catch {
      // A transient read failure keeps the last known state on screen.
    } finally {
      if (polling.current === request) polling.current = null;
    }
  }, [bridge, open]);

  useBridgeEvent(Events.adminActivityChanged, () => readNow.current());

  // Poll while mounted (only the acting administrator reaches this button).
  useEffect(() => {
    let cancelled = false;
    let timer: number | undefined;
    let reading = false;
    let changed = false;
    const tick = async () => {
      // The server said this profile is not the acting administrator: stop
      // asking rather than polling a refused read forever.
      if (unavailable.current) return;
      // A change announced during a read may not be in its answer.
      changed = true;
      if (reading) return;
      reading = true;
      window.clearTimeout(timer);
      while (changed && !cancelled && !unavailable.current) {
        changed = false;
        await refresh();
      }
      reading = false;
      if (!cancelled && !unavailable.current) timer = window.setTimeout(tick, nextInterval());
    };
    readNow.current = () => void tick();
    const nextInterval = () => {
      const current = latest.current;
      if (!current) return QUIET_INTERVAL_MS;
      if (current.failure) return FAILED_INTERVAL_MS;
      if (current.isLive) return LIVE_INTERVAL_MS;
      if (open || current.watchingCount > 0 || current.jobs.length > 0) return ACTIVE_INTERVAL_MS;
      return QUIET_INTERVAL_MS;
    };
    timer = window.setTimeout(tick, 0);
    return () => {
      cancelled = true;
      if (timer !== undefined) window.clearTimeout(timer);
    };
    // Re-arm when the popover opens/closes so the cadence follows it.
  }, [refresh, open]);

  // Position the popover under the button and close on outside press / Escape.
  useEffect(() => {
    if (!open) return;
    const trigger = triggerRef.current;
    if (trigger) {
      const rect = trigger.getBoundingClientRect();
      setAnchor({ top: rect.bottom + POPOVER_GAP_PX, right: window.innerWidth - rect.right });
    }
    const onPointerDown = (event: MouseEvent) => {
      const target = event.target as Node;
      if (popoverRef.current?.contains(target)) return;
      if (triggerRef.current?.contains(target)) return;
      setOpen(false);
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape") setOpen(false);
    };
    document.addEventListener("mousedown", onPointerDown, true);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onPointerDown, true);
      document.removeEventListener("keydown", onKey);
    };
  }, [open]);

  const watching = state?.watchingCount ?? 0;
  const activeJobs = state?.jobs.length ?? 0;
  const hasActivity = watching > 0 || activeJobs > 0;
  const tooltip = hasActivity
    ? `${t("Server activity")} · ${t(watching === 1 ? "1 stream playing" : "{count} streams playing", { count: watching })}`
    : t("Server activity");

  // The server refused the acting-admin read: the control leaves the toolbar.
  // Checked after every hook so the hook order never changes.
  if (state?.available === false) return null;

  return (
    <div ref={triggerRef} className="astrid-activity">
      <Tooltip label={tooltip} placement="bottom" disabled={open}>
        <button
          type="button"
          className="astrid-activity-button"
          data-active={hasActivity || undefined}
          onClick={() => setOpen((value) => !value)}
          aria-haspopup="dialog"
          aria-expanded={open}
          aria-label={tooltip}
        >
          <Icon name="activity" size={24} />
          {hasActivity ? (
            <span className="astrid-activity-button__pill" aria-hidden="true">
              {watching > 0 ? (watching > 99 ? "99+" : String(watching)) : String(activeJobs)}
            </span>
          ) : null}
        </button>
      </Tooltip>

      {open
        ? createPortal(
            <div
              ref={popoverRef}
              className="astrid-activity-popover"
              role="dialog"
              aria-label={t("Server activity")}
              style={{
                position: "fixed",
                top: anchor?.top ?? 52,
                right: anchor?.right ?? 60,
                zIndex: 4000,
              }}
            >
              <header className="astrid-activity-popover__header">
                <h2 className="astrid-activity-popover__title">{t("Server activity")}</h2>
                {watching > 0 ? <span className="astrid-activity-pill">{watching}</span> : null}
              </header>

              {state?.failure ? (
                <div className="astrid-activity-popover__error" role="alert">
                  <Icon name="warningCircle" size={14} />
                  <span>{state.failure.message}</span>
                </div>
              ) : state === null ? (
                <p className="astrid-activity-popover__empty">{t("Checking…")}</p>
              ) : !hasActivity ? (
                <div className="astrid-activity-popover__quiet">
                  <Icon name="activity" size={20} className="astrid-activity-popover__quiet-icon" />
                  <p className="astrid-activity-popover__empty">
                    {t("Nothing playing right now.")}
                  </p>
                  <p className="astrid-activity-popover__hint">
                    {t("When a stream is started that uses your server, it will show up here.")}
                  </p>
                </div>
              ) : (
                <ul className="astrid-activity-list">
                  {state.streams.map((stream, index) => {
                    const { itemID } = stream;
                    const content = (
                      <>
                        <StreamArtwork stream={stream} />
                        <span className="astrid-activity-row__text">
                          <span className="astrid-activity-row__title">{stream.mediaTitle}</span>
                          <span className="astrid-activity-row__detail">{stream.detail}</span>
                        </span>
                        {stream.isPaused ? (
                          <span className="astrid-activity-row__state">{t("Paused")}</span>
                        ) : null}
                      </>
                    );
                    return (
                      <li key={`${itemID ?? stream.mediaTitle}-${index}`}>
                        {itemID ? (
                          <button
                            type="button"
                            className="astrid-activity-row"
                            onClick={() => {
                              setOpen(false);
                              openTitle(itemID);
                            }}
                          >
                            {content}
                          </button>
                        ) : (
                          <div className="astrid-activity-row">{content}</div>
                        )}
                      </li>
                    );
                  })}
                  {state.jobs.map((job) => (
                    <li key={job.id} className="astrid-activity-row">
                      <Icon
                        name="refresh"
                        size={13}
                        className="astrid-activity-row__icon astrid-spin"
                      />
                      <span className="astrid-activity-row__text">
                        <span className="astrid-activity-row__title">{job.title}</span>
                        {job.progressLabel ? (
                          <span className="astrid-activity-row__detail">{job.progressLabel}</span>
                        ) : null}
                      </span>
                    </li>
                  ))}
                </ul>
              )}

              <footer className="astrid-activity-popover__footer">
                <Button type="button" size="sm" onClick={() => void refresh()}>
                  {t("Refresh")}
                </Button>
              </footer>
            </div>,
            document.body,
          )
        : null}
    </div>
  );
}
