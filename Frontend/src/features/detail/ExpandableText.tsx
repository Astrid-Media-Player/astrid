import { useId, useLayoutEffect, useRef, useState } from "react";
import { t } from "../../i18n";

/** The person biography and title overview use the same six-line disclosure. */
export function ExpandableText({ text, className }: { text: string; className: string }) {
  const id = useId();
  const paragraph = useRef<HTMLParagraphElement>(null);
  const [expanded, setExpanded] = useState(false);
  const [long, setLong] = useState(text.length > 420 || text.split("\n").length > 5);

  useLayoutEffect(() => {
    const node = paragraph.current;
    if (!node || typeof ResizeObserver === "undefined") return;
    const measure = () => {
      // WebKit can exclude clamped lines from scrollHeight. Measure the
      // unclamped paragraph at its actual width before the next paint.
      const clamped = node.classList.contains("is-collapsed");
      if (clamped) node.classList.remove("is-collapsed");
      const height = node.getBoundingClientRect().height;
      const line = parseFloat(getComputedStyle(node).lineHeight);
      if (clamped) node.classList.add("is-collapsed");
      if (height && line) setLong(height > line * 6 + 1);
    };
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(node);
    return () => observer.disconnect();
  }, [text]);

  return (
    <div className={className + "-wrap"}>
      <p id={id} ref={paragraph} className={className + (long && !expanded ? " is-collapsed" : "")}>
        {text}
      </p>
      {long && (
        <button
          type="button"
          className={className + "-toggle"}
          aria-controls={id}
          aria-expanded={expanded}
          onClick={() => setExpanded((value) => !value)}
        >
          {expanded ? t("Show less") : t("Show more")}
        </button>
      )}
    </div>
  );
}
