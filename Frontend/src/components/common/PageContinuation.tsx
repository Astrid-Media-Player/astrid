import { Button } from "./Button";
import { useCallback, useEffect, useRef, useState } from "react";
import { t } from "../../i18n";

export function pageAdvanced(shown: number, next?: { items: readonly unknown[] }): boolean {
  return !!next && next.items.length > shown;
}

// Native returns the entire accumulated grid. A failed continuation can
// resolve with the same cards and cursor, so pause until an explicit retry.
export function PageContinuation({
  shown,
  loadMore,
  direction = "after",
}: {
  shown: number;
  loadMore: () => Promise<{ items: readonly unknown[] } | undefined>;
  /** `before` loads the page above a jumped-to window; `after` continues below. */
  direction?: "after" | "before";
}) {
  const marker = useRef<HTMLDivElement>(null);
  const [status, setStatus] = useState<"ready" | "loading" | "retry">("ready");
  const request = useCallback(async () => {
    setStatus("loading");
    const next = await loadMore();
    setStatus(pageAdvanced(shown, next) ? "ready" : "retry");
  }, [loadMore, shown]);

  useEffect(() => {
    if (status !== "ready" || !marker.current) return;
    let active = true;
    const observer = new IntersectionObserver(
      (entries) => {
        if (active && entries.some((entry) => entry.isIntersecting)) {
          active = false;
          observer.disconnect();
          void request();
        }
      },
      {
        root: marker.current.closest(
          ".astrid-page, .astrid-collection-content__scroll, .astrid-quick-search__list",
        ),
        rootMargin: direction === "before" ? "300px 0px 0px 0px" : "0px 0px 600px 0px",
      },
    );
    observer.observe(marker.current);
    return () => {
      active = false;
      observer.disconnect();
    };
  }, [direction, status, request]);

  return (
    <div
      className="astrid-page-continuation"
      data-direction={direction === "before" ? "before" : undefined}
      ref={marker}
      role="status"
    >
      {status === "retry" ? (
        <Button type="button" onClick={request}>
          {t("Try again")}
        </Button>
      ) : status === "loading" ? (
        direction === "before" ? (
          t("Loading earlier…")
        ) : (
          t("Loading more…")
        )
      ) : null}
    </div>
  );
}
