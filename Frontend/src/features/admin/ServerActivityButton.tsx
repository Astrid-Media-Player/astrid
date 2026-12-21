import { useCallback, useEffect, useId, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Commands } from "../../bridge/types";
import type { AdminActivityState } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { Icon } from "../../components/common/Icon";
import { Skeleton } from "../../components/common/Skeleton";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useArtworkImage } from "../../components/media/ArtworkUpdates";
import { t } from "../../i18n";

/** Poll cadence matching the native heartbeat: quicker while activity is
 * happening or the popover is open, slower when quiet. */
const ACTIVE_INTERVAL_MS = 10_000;
const QUIET_INTERVAL_MS = 30_000;
const FAILED_INTERVAL_MS = 60_000;

/** Gap between the trigger and the popover underneath it. */
const POPOVER_GAP_PX = 6;
/** Gap between the trigger and the tooltip pill (matches the `.astrid-tooltip`
 * pill's offset in base.css). */
const TOOLTIP_GAP_PX = 6;
/** Space kept between the tooltip pill and the window's edges. */
const TOOLTIP_EDGE_INSET_PX = 8;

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
  const tooltipID = useId();
  const [state, setState] = useState<AdminActivityState | null>(null);
  const [open, setOpen] = useState(false);
  const [anchor, setAnchor] = useState<{ top: number; right: number } | null>(null);
  // Where the hover/focus label sits (fixed to the viewport), or null while
  // hidden. The label is portaled to the body rather than drawn as a
  // pseudo-element on the trigger: the trigger lives inside the toolbar's
  // stacking context (z-index 1), so an in-flow pill could never rise above
  // the Settings dialog (z-index 3500) that opens over the shell.
  const [tooltipAnchor, setTooltipAnchor] = useState<{ top: number; right: number } | null>(null);
  const triggerRef = useRef<HTMLDivElement>(null);
  const popoverRef = useRef<HTMLDivElement>(null);
  const tooltipRef = useRef<HTMLDivElement>(null);
  const hovering = useRef(false);
  const focusing = useRef(false);
  const polling = useRef<{ open: boolean } | null>(null);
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
      setState(next);
    } catch {
      // A transient read failure keeps the last known state on screen.
    } finally {
      if (polling.current === request) polling.current = null;
    }
  }, [bridge, open]);

  // Poll while mounted (only the acting administrator reaches this button).
  useEffect(() => {
    let cancelled = false;
    let timer: number | undefined;
    const tick = async () => {
      await refresh();
      if (cancelled) return;
      // The server said this profile is not the acting administrator: stop
      // asking rather than polling a refused read forever.
      if (unavailable.current) return;
      timer = window.setTimeout(tick, nextInterval());
    };
    const nextInterval = () => {
      const current = state;
      if (!current) return QUIET_INTERVAL_MS;
      if (current.failure) return FAILED_INTERVAL_MS;
      if (open || current.watchingCount > 0 || current.jobs.length > 0) return ACTIVE_INTERVAL_MS;
      return QUIET_INTERVAL_MS;
    };
    timer = window.setTimeout(tick, 0);
    return () => {
      cancelled = true;
      if (timer !== undefined) window.clearTimeout(timer);
    };
    // Re-arm when the popover opens/closes so the cadence follows it.
    // eslint-disable-next-line react-hooks/exhaustive-deps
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

  // The label shows while the trigger is hovered or keyboard-focused and the
  // popover it introduces is closed.
  const showTooltip = tooltipAnchor !== null && !open;

  // Anchor the pill under the trigger once it is mounted and measured: the
  // right edge lines up with the trigger (so a long label extends leftwards,
  // into the window) and is clamped so the pill stays inside the viewport.
  // Re-runs when the copy changes so the measured width follows the text.
  useLayoutEffect(() => {
    if (!showTooltip) return;
    const trigger = triggerRef.current;
    const tip = tooltipRef.current;
    if (!trigger || !tip) return;
    const rect = trigger.getBoundingClientRect();
    const right = Math.min(
      Math.max(TOOLTIP_EDGE_INSET_PX, window.innerWidth - rect.right),
      window.innerWidth - TOOLTIP_EDGE_INSET_PX - tip.offsetWidth,
    );
    setTooltipAnchor((current) =>
      current && current.top === rect.bottom + TOOLTIP_GAP_PX && current.right === right
        ? current
        : { top: rect.bottom + TOOLTIP_GAP_PX, right },
    );
  }, [showTooltip, tooltip]);

  // Follow the trigger across window resizes while the label is up.
  useLayoutEffect(() => {
    if (!showTooltip) return;
    const reposition = () => {
      const trigger = triggerRef.current;
      const tip = tooltipRef.current;
      if (!trigger || !tip) return;
      const rect = trigger.getBoundingClientRect();
      const right = Math.min(
        Math.max(TOOLTIP_EDGE_INSET_PX, window.innerWidth - rect.right),
        window.innerWidth - TOOLTIP_EDGE_INSET_PX - tip.offsetWidth,
      );
      setTooltipAnchor({ top: rect.bottom + TOOLTIP_GAP_PX, right });
    };
    window.addEventListener("resize", reposition);
    return () => window.removeEventListener("resize", reposition);
  }, [showTooltip]);

  // The server refused the acting-admin read: the control leaves the toolbar.
  // Checked after every hook so the hook order never changes.
  if (state?.available === false) return null;

  return (
    <div
      ref={triggerRef}
      className="astrid-activity"
      onMouseEnter={() => {
        hovering.current = true;
        if (!open) setTooltipAnchor({ top: 0, right: 0 });
      }}
      onMouseLeave={() => {
        hovering.current = false;
        if (!focusing.current) setTooltipAnchor(null);
      }}
    >
      <button
        type="button"
        className="astrid-activity-button"
        data-active={hasActivity || undefined}
        onClick={() => setOpen((value) => !value)}
        onFocus={(event) => {
          // Keyboard focus raises the label; a pointer press is opening the
          // popover instead.
          if (!event.currentTarget.matches(":focus-visible")) return;
          focusing.current = true;
          if (!open) setTooltipAnchor({ top: 0, right: 0 });
        }}
        onBlur={() => {
          focusing.current = false;
          if (!hovering.current) setTooltipAnchor(null);
        }}
        aria-haspopup="dialog"
        aria-expanded={open}
        aria-label={tooltip}
        aria-describedby={showTooltip ? tooltipID : undefined}
      >
        <Icon name="activity" size={24} />
        {hasActivity ? (
          <span className="astrid-activity-button__pill" aria-hidden="true">
            {watching > 0 ? (watching > 99 ? "99+" : String(watching)) : String(activeJobs)}
          </span>
        ) : null}
      </button>

      {createPortal(
        <div
          ref={tooltipRef}
          id={tooltipID}
          role="tooltip"
          className="astrid-activity-tooltip"
          data-visible={showTooltip || undefined}
          style={showTooltip ? { top: tooltipAnchor.top, right: tooltipAnchor.right } : undefined}
        >
          {tooltip}
        </div>,
        document.body,
      )}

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
                        className="astrid-activity-row__icon astrid-activity-row__icon--spin"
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
                <button
                  type="button"
                  className="astrid-button"
                  data-size="sm"
                  onClick={() => void refresh()}
                >
                  {t("Refresh")}
                </button>
              </footer>
            </div>,
            document.body,
          )
        : null}
    </div>
  );
}
