import { useLayoutEffect, useRef } from "react";

/** One moving background per positioned list, including grouped and scrolling sidebars. */
export function SelectionIndicator({
  className,
  itemSelector,
  selectedSelector,
}: {
  className: string;
  itemSelector: string;
  selectedSelector: string;
}) {
  const ref = useRef<HTMLSpanElement>(null);

  useLayoutEffect(() => {
    const pill = ref.current;
    const list = pill?.parentElement;
    if (!pill || !list) return;

    const measure = () => {
      const row = list.querySelector<HTMLElement>(itemSelector + selectedSelector);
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
    list.querySelectorAll(itemSelector).forEach((row) => observer?.observe(row));
    window.addEventListener("resize", measure);
    return () => {
      observer?.disconnect();
      window.removeEventListener("resize", measure);
    };
  });

  return <span ref={ref} className={className} aria-hidden="true" />;
}
