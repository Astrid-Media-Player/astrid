import { useEffect, useRef, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands, Events } from "../../bridge/types";
import type { PlaybackStateSnapshot, WrappedInvitationAnswer } from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import { ContextMenu } from "../../components/menus/ContextMenu";
import { showToast } from "../../components/common/toasts";
import { prefersReducedMotion } from "../../utils/reducedMotion";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { t } from "../../i18n";
import { Gift } from "./Gift";

const OVERLAYS = '[role="dialog"], [role="alertdialog"], [role="menu"], [role="listbox"]';

/** Turns true, and stays true, once nothing covers the page. */
function useClearPage(enabled: boolean): boolean {
  const [clear, setClear] = useState(false);
  useEffect(() => {
    if (!enabled || clear) return;
    const check = () => {
      if (!document.hidden && !document.querySelector(OVERLAYS)) setClear(true);
    };
    const observer = new MutationObserver(check);
    observer.observe(document.body, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ["role"],
    });
    document.addEventListener("visibilitychange", check);
    check();
    return () => {
      observer.disconnect();
      document.removeEventListener("visibilitychange", check);
    };
  }, [enabled, clear]);
  return clear;
}

/**
 * The present that sits in the toolbar through the season. Silo awards one
 * invitation a year to one device. Winning it hangs a gift tag on the present,
 * so it is claimed only when the tag could be seen at once.
 */
export function WrappedPresent({
  year,
  inviting,
  ready,
  onOpen,
}: {
  year: number;
  /** This session may claim the season's invitation. */
  inviting: boolean;
  /** The page behind is loaded and the server is reachable. */
  ready: boolean;
  onOpen: (from: Element) => void;
}) {
  const bridge = useBridge();
  const [playing, setPlaying] = useState(false);
  useBridgeEvent<PlaybackStateSnapshot>(Events.playbackState, (state) =>
    setPlaying(state.mode !== "hidden"),
  );
  const [awarded, setAwarded] = useState(false);
  const [dismissed, setDismissed] = useState(false);
  const container = useRef<HTMLDivElement>(null);
  const canClaim = useClearPage(!dismissed && inviting && ready && !playing);
  const present = useRef<HTMLButtonElement>(null);
  const claimed = useRef(false);

  useEffect(() => {
    if (!canClaim || claimed.current) return;
    claimed.current = true;
    bridge
      .send<WrappedInvitationAnswer>(Commands.wrappedClaimInvitation, {})
      .then((answer) => setAwarded(answer.prompt))
      .catch(() => {});
  }, [bridge, canClaim]);

  if (dismissed) return null;

  const dismiss = async () => {
    const node = container.current;
    if (!node || node.inert) return;
    node.inert = true;
    // ContextMenu restores focus to the trigger, which is about to disappear.
    const next = node.nextElementSibling;
    if (next instanceof HTMLButtonElement) next.focus({ preventScroll: true });
    const fade = prefersReducedMotion()
      ? undefined
      : node.animate?.({ opacity: [1, 0] }, { duration: 120, fill: "forwards" });
    try {
      await Promise.all([bridge.send(Commands.wrappedDismissPresent, { year }), fade?.finished]);
      setDismissed(true);
    } catch {
      fade?.cancel();
      node.inert = false;
      showToast({ message: t("Could not dismiss the present."), tone: "error" });
    }
  };

  const open = () => {
    setAwarded(false);
    if (present.current) onOpen(present.current);
  };
  const label = t("Unwrap your {year}", { year: String(year) });
  return (
    <div ref={container} className="wrapped-present" data-awarded={awarded || undefined}>
      <ContextMenu
        surface="chrome"
        items={[{ id: "dismiss", label: t("Dismiss"), icon: "close" }]}
        onSelect={() => void dismiss()}
      >
        {(expanded) => (
          <Tooltip disabled={expanded} label={awarded ? undefined : label}>
            <button
              ref={present}
              type="button"
              className="wrapped-present__button"
              aria-label={label}
              onClick={open}
            >
              <Gift />
            </button>
          </Tooltip>
        )}
      </ContextMenu>
      {awarded ? (
        <div className="wrapped-tag" role="status">
          <button type="button" className="wrapped-tag__open" onClick={open}>
            <strong>{t("A present for you!")}</strong>
            <span>{t("Your {year} is ready to unwrap", { year: String(year) })}</span>
          </button>
          <button
            type="button"
            className="wrapped-tag__close"
            aria-label={t("Not now")}
            onClick={() => {
              setAwarded(false);
              void bridge.send(Commands.wrappedDismissInvitation, {}).catch(() => {});
            }}
          >
            <Icon name="close" size={12} weight="bold" />
          </button>
        </div>
      ) : null}
    </div>
  );
}
