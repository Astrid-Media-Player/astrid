import { forwardRef, useLayoutEffect, useRef, type ComponentPropsWithoutRef } from "react";
import { Icon, type IconName } from "../common/Icon";

export const SIDEBAR_ICON_SIZE = 18;

interface SidebarRowProps extends ComponentPropsWithoutRef<"button"> {
  icon: IconName;
  selected: boolean;
}

/** Shared presentation for navigation links and sidebar tabs. */
export const SidebarRow = forwardRef<HTMLButtonElement, SidebarRowProps>(function SidebarRow(
  { icon, selected, className, children, ...props },
  ref,
) {
  return (
    <button
      {...props}
      ref={ref}
      type="button"
      className={`astrid-nav-row ${className ?? ""}`}
      data-selected={selected || undefined}
    >
      <Icon name={icon} size={SIDEBAR_ICON_SIZE} weight={selected ? "fill" : "regular"} />
      {children}
    </button>
  );
});

/** One moving background per positioned list, including grouped and scrolling sidebars. */
export function SidebarIndicator() {
  const ref = useRef<HTMLSpanElement>(null);

  useLayoutEffect(() => {
    const pill = ref.current;
    const list = pill?.parentElement;
    if (!pill || !list) return;

    const measure = () => {
      const row = list.querySelector<HTMLElement>(".astrid-nav-row[data-selected]");
      if (!row) {
        delete pill.dataset.ready;
        pill.removeAttribute("style");
        return;
      }

      // The sheet scales as it opens. Use layout coordinates within it so the
      // opening transform doesn't get applied a second time to the highlight.
      const bounds = list.getBoundingClientRect();
      const target = row.getBoundingClientRect();
      const scale = list.offsetWidth && bounds.width ? bounds.width / list.offsetWidth : 1;
      const left = (target.left - bounds.left) / scale + list.scrollLeft;
      const top = (target.top - bounds.top) / scale + list.scrollTop;
      pill.style.transform = `translate(${left}px, ${top}px)`;
      pill.style.width = `${target.width / scale}px`;
      pill.style.height = `${target.height / scale}px`;
      pill.dataset.ready = "true";
    };

    measure();
    const observer = typeof ResizeObserver !== "undefined" ? new ResizeObserver(measure) : null;
    observer?.observe(list);
    list.querySelectorAll(".astrid-nav-row").forEach((row) => observer?.observe(row));
    window.addEventListener("resize", measure);
    return () => {
      observer?.disconnect();
      window.removeEventListener("resize", measure);
    };
  });

  return <span ref={ref} className="astrid-sidebar__pill" aria-hidden="true" />;
}
