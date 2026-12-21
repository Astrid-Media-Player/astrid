import { type CSSProperties, useId, useLayoutEffect, useRef, useState } from "react";
import { t } from "../../i18n";

/** A description that collapses to a fixed number of lines with a disclosure.
 * Title and person detail screens use six lines; the Continue Watching banner
 * uses two. */
export function ExpandableText({
  text,
  className,
  lines = 6,
  inert = false,
}: {
  text: string;
  className: string;
  /** Lines shown while collapsed. */
  lines?: number;
  /** Keep the disclosure out of the tab order while a banner fades out. */
  inert?: boolean;
}) {
  const id = useId();
  const paragraph = useRef<HTMLParagraphElement>(null);
  const [expanded, setExpanded] = useState(false);
  const [long, setLong] = useState(text.length > lines * 70 || text.split("\n").length > lines);

  useLayoutEffect(() => {
    const node = paragraph.current;
    setExpanded(false);
    if (!node) return;
    const fallback = text.length > lines * 70 || text.split("\n").length > lines;
    if (typeof ResizeObserver === "undefined") {
      setLong(fallback);
      return;
    }
    const measure = () => {
      // WebKit can exclude clamped lines from scrollHeight. Measure the
      // unclamped paragraph at its actual width before the next paint.
      const clamped = node.classList.contains("is-collapsed");
      if (clamped) node.classList.remove("is-collapsed");
      const height = node.getBoundingClientRect().height;
      const line = parseFloat(getComputedStyle(node).lineHeight);
      if (clamped) node.classList.add("is-collapsed");
      if (height && line) setLong(height > line * lines + 1);
      else setLong(fallback);
    };
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(node);
    return () => observer.disconnect();
  }, [text, lines]);

  const style = { "--expandable-lines": lines } as CSSProperties;

  return (
    <div className={`${className}-wrap astrid-expandable-text`} style={style}>
      <p
        id={id}
        ref={paragraph}
        className={`${className} astrid-expandable-text__paragraph${long && !expanded ? " is-collapsed" : ""}`}
      >
        {text}
      </p>
      {long && (
        <button
          type="button"
          className={`${className}-toggle astrid-expandable-text__toggle`}
          aria-controls={id}
          aria-expanded={expanded}
          tabIndex={inert ? -1 : undefined}
          onClick={() => setExpanded((value) => !value)}
        >
          {expanded ? t("Show less") : t("Show more")}
        </button>
      )}
    </div>
  );
}
