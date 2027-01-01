import { useEffect, useRef, useState, type ReactNode } from "react";
import { Icon } from "./Icon";

export function AccordionIndicator({ size }: { size: number }) {
  return <Icon name="chevronRight" size={size} className="astrid-accordion-indicator" />;
}

/** WebKit doesn't focus a clicked button. Return focus before hiding its panel. */
export function restoreAccordionFocus(trigger: HTMLButtonElement) {
  const panelID = trigger.getAttribute("aria-controls");
  const panel = panelID && trigger.ownerDocument.getElementById(panelID);
  if (panel && panel.contains(trigger.ownerDocument.activeElement)) {
    trigger.focus({ preventScroll: true });
  }
}

export function AccordionPanel({
  id,
  expanded,
  unmountOnCollapse = false,
  children,
}: {
  id: string;
  expanded: boolean;
  unmountOnCollapse?: boolean;
  children: ReactNode;
}) {
  const panel = useRef<HTMLDivElement>(null);
  const [retained, setRetained] = useState(expanded);
  if (unmountOnCollapse && expanded && !retained) setRetained(true);

  useEffect(() => {
    if (!unmountOnCollapse || expanded || !retained) return;
    let current = true;
    const release = () => {
      if (!current) return;
      setRetained(false);
    };
    const collapse = panel.current
      ?.getAnimations?.()
      .find(
        (animation) =>
          "transitionProperty" in animation &&
          animation.transitionProperty === "grid-template-rows",
      );
    if (!collapse) {
      release();
      return;
    }
    // Reopening invalidates the outgoing transition. Cancellation also settles
    // the panel if the system switches to Reduce Motion during a close.
    void collapse.finished.then(release, release);
    return () => {
      current = false;
    };
  }, [expanded, retained, unmountOnCollapse]);

  return (
    <div
      id={id}
      ref={panel}
      className="astrid-accordion-panel"
      data-expanded={expanded || undefined}
      aria-hidden={expanded ? undefined : true}
      {...(expanded ? {} : { inert: "" })}
    >
      <div className="astrid-accordion-body">
        {(!unmountOnCollapse || retained || expanded) && children}
      </div>
    </div>
  );
}
