import { useEffect, useId, useLayoutEffect, useRef, useState } from "react";
import type { CSSProperties } from "react";
import { createPortal } from "react-dom";
import type { EpisodeSummaryPayload } from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import { menuBounds } from "../../components/forms/selectNavigation";
import { t } from "../../i18n";

/**
 * Episode-to-episode navigation for a season: previous/next chevrons on the
 * outsides and a list trigger in the middle that opens the season's episodes.
 * The current episode is highlighted in the brand colour with a tick at the
 * end of its row.
 */
export function EpisodeNavigator({
  episodes,
  currentEpisodeID,
  onOpenEpisode,
}: {
  episodes: EpisodeSummaryPayload[];
  currentEpisodeID: string;
  onOpenEpisode: (episodeID: string) => void;
}) {
  const [open, setOpen] = useState(false);
  const [menuStyle, setMenuStyle] = useState<CSSProperties | null>(null);
  const [scrollHints, setScrollHints] = useState({ up: false, down: false });
  const rootRef = useRef<HTMLDivElement>(null);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);
  const menuID = useId();
  const currentIndex = episodes.findIndex((episode) => episode.id === currentEpisodeID);
  const previous = currentIndex > 0 ? episodes[currentIndex - 1] : undefined;
  const next =
    currentIndex >= 0 && currentIndex < episodes.length - 1
      ? episodes[currentIndex + 1]
      : undefined;

  useEffect(() => {
    setOpen(false);
  }, [currentEpisodeID]);

  useEffect(() => {
    if (!open) {
      setMenuStyle(null);
      setScrollHints((current) =>
        current.up || current.down ? { up: false, down: false } : current,
      );
      return;
    }
    const place = () => {
      const trigger = triggerRef.current;
      if (!trigger) return;
      setMenuStyle({
        ...menuBounds(trigger.getBoundingClientRect(), window.innerWidth, window.innerHeight),
        position: "fixed",
        zIndex: 4100,
      });
    };
    const onPointerDown = (event: MouseEvent) => {
      const target = event.target as Node;
      if (rootRef.current?.contains(target) || menuRef.current?.contains(target)) return;
      setOpen(false);
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      event.preventDefault();
      setOpen(false);
      triggerRef.current?.focus();
    };
    const onScroll = (event: Event) => {
      if (menuRef.current?.contains(event.target as Node)) return;
      setOpen(false);
    };
    const onResize = () => setOpen(false);
    place();
    document.addEventListener("mousedown", onPointerDown, true);
    document.addEventListener("keydown", onKeyDown);
    window.addEventListener("scroll", onScroll, true);
    window.addEventListener("resize", onResize);
    return () => {
      document.removeEventListener("mousedown", onPointerDown, true);
      document.removeEventListener("keydown", onKeyDown);
      window.removeEventListener("scroll", onScroll, true);
      window.removeEventListener("resize", onResize);
    };
  }, [open]);

  const syncScrollHints = () => {
    const menu = menuRef.current;
    if (!menu) return;
    const up = menu.scrollTop > 2;
    const down = menu.scrollTop + menu.clientHeight < menu.scrollHeight - 2;
    setScrollHints((current) =>
      current.up === up && current.down === down ? current : { up, down },
    );
  };

  useLayoutEffect(() => {
    if (!open || !menuStyle) return;
    const menu = menuRef.current;
    const target =
      menu?.querySelector<HTMLButtonElement>('[aria-checked="true"]') ??
      menu?.querySelector<HTMLButtonElement>("button:enabled");
    target?.focus({ preventScroll: true });
    if (menu && target) {
      const menuRect = menu.getBoundingClientRect();
      const targetRect = target.getBoundingClientRect();
      if (menuRect.height > 0 && targetRect.height > 0) {
        const relativeTop = targetRect.top - menuRect.top + menu.scrollTop;
        menu.scrollTop = Math.max(0, relativeTop - (menu.clientHeight - targetRect.height) / 2);
      }
    }
    syncScrollHints();
  }, [open, menuStyle]);

  const choose = (episodeID: string) => {
    setOpen(false);
    triggerRef.current?.focus();
    if (episodeID !== currentEpisodeID) onOpenEpisode(episodeID);
  };

  return (
    <div
      className="astrid-episode-nav"
      ref={rootRef}
      role="group"
      aria-label={t("Episode navigation")}
    >
      <Tooltip label={t("Previous episode")}>
        <button
          type="button"
          className="astrid-episode-nav__button"
          aria-label={t("Previous episode")}
          disabled={!previous}
          onClick={() => previous && onOpenEpisode(previous.id)}
        >
          <Icon name="chevronLeft" size={18} />
        </button>
      </Tooltip>
      <Tooltip label={t("Episodes")}>
        <button
          ref={triggerRef}
          type="button"
          className="astrid-episode-nav__button astrid-episode-nav__trigger"
          aria-label={t("Episodes")}
          aria-haspopup="menu"
          aria-expanded={open}
          aria-controls={open ? menuID : undefined}
          disabled={episodes.length === 0}
          onClick={() => setOpen((value) => !value)}
        >
          <Icon name="list" size={18} />
          <Icon name="chevronDown" size={10} className="astrid-episode-nav__chevron" />
        </button>
      </Tooltip>
      <Tooltip label={t("Next episode")}>
        <button
          type="button"
          className="astrid-episode-nav__button"
          aria-label={t("Next episode")}
          disabled={!next}
          onClick={() => next && onOpenEpisode(next.id)}
        >
          <Icon name="chevronRight" size={18} />
        </button>
      </Tooltip>
      {open && menuStyle
        ? createPortal(
            <div
              ref={menuRef}
              id={menuID}
              className="astrid-menu astrid-episode-nav__menu"
              role="menu"
              aria-label={t("Episodes in this season")}
              style={menuStyle}
              data-can-scroll-up={scrollHints.up || undefined}
              data-can-scroll-down={scrollHints.down || undefined}
              onScroll={syncScrollHints}
              onKeyDown={(event) => {
                if (event.key === "Tab") {
                  setOpen(false);
                  return;
                }
                if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
                event.preventDefault();
                const buttons = Array.from(
                  event.currentTarget.querySelectorAll<HTMLButtonElement>("button:enabled"),
                );
                const index = buttons.findIndex((button) => button === document.activeElement);
                const step = event.key === "ArrowDown" ? 1 : -1;
                buttons[(index + step + buttons.length) % buttons.length]?.focus();
              }}
            >
              {episodes.map((episode) => {
                const current = episode.id === currentEpisodeID;
                return (
                  <button
                    key={episode.id}
                    type="button"
                    className="astrid-menu-item astrid-episode-nav__item"
                    role="menuitemradio"
                    aria-checked={current}
                    data-selected={current || undefined}
                    onClick={() => choose(episode.id)}
                  >
                    <span className="astrid-episode-nav__number">
                      {episode.episodeNumberEnd && episode.episodeNumberEnd > episode.episodeNumber
                        ? t("Episodes {start}–{end}", {
                            start: episode.episodeNumber,
                            end: episode.episodeNumberEnd,
                          })
                        : t("Episode {number}", { number: episode.episodeNumber })}
                    </span>
                    <span className="astrid-episode-nav__title">{episode.title}</span>
                    {current ? (
                      <Icon name="check" size={16} className="astrid-episode-nav__check" />
                    ) : null}
                  </button>
                );
              })}
            </div>,
            document.body,
          )
        : null}
    </div>
  );
}
