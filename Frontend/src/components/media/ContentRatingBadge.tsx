// A content-rating pill with a native-interpreted guidance tooltip. The badge
// always keeps the original rating text; the tooltip shows the issuing body,
// plain-English meaning, age guidance, restrictions and enforcement note.
import type { CSSProperties } from "react";
import type { ContentRatingDetailPayload, ContentRatingGuidancePayload } from "../../bridge/types";
import { t } from "../../i18n";
import { Tooltip } from "../common/Tooltip";

function mediumLabel(medium: ContentRatingDetailPayload["medium"]): string {
  return medium === "television" ? t("Television") : t("Film");
}

function enforcementLabel(enforcement: ContentRatingDetailPayload["enforcement"]): string {
  switch (enforcement) {
    case "legal":
      return t("Legal classification — enforced by law");
    case "voluntaryCinema":
      return t("Voluntary cinema policy — not a legal restriction");
    case "advisory":
      return t("Advisory guidance — not legally enforced");
  }
}

function DetailBody({ detail }: { detail: ContentRatingDetailPayload }) {
  return (
    <>
      <p className="astrid-rating-tip__summary">{detail.summary}</p>
      {detail.guidance ? <p className="astrid-rating-tip__guidance">{detail.guidance}</p> : null}
      {detail.restriction ? (
        <p className="astrid-rating-tip__restriction">{detail.restriction}</p>
      ) : null}
      <div className="astrid-rating-tip__enforcement" data-enforcement={detail.enforcement}>
        {enforcementLabel(detail.enforcement)}
      </div>
    </>
  );
}

function detailHeading(detail: ContentRatingDetailPayload): string {
  return `${detail.authority} · ${detail.country} · ${mediumLabel(detail.medium)}`;
}

function authorityLine(detail: ContentRatingDetailPayload): string {
  return `${detail.authority} · ${mediumLabel(detail.medium)}`;
}

function detailAccessibleText(detail: ContentRatingDetailPayload): string {
  return [
    detailHeading(detail),
    detail.summary,
    detail.guidance,
    detail.restriction,
    enforcementLabel(detail.enforcement),
  ]
    .filter(Boolean)
    .join(" ");
}

function ContentRatingTooltip({
  rating,
  guidance,
}: {
  rating: string;
  guidance?: ContentRatingGuidancePayload;
}) {
  const original = guidance?.original || rating;
  if (!guidance) {
    return (
      <div className="astrid-rating-tip">
        <div className="astrid-rating-tip__heading">{original}</div>
        <p className="astrid-rating-tip__summary">
          {t("No classification guidance is available for this rating.")}
        </p>
      </div>
    );
  }
  if (guidance.status === "ambiguous") {
    return (
      <div className="astrid-rating-tip">
        <div className="astrid-rating-tip__heading">{original}</div>
        <div className="astrid-rating-tip__meta">{t("Rating system not specified")}</div>
        <p className="astrid-rating-tip__summary">
          {t(
            "This rating is used by more than one classification system. Its country and rules depend on the issuing body.",
          )}
        </p>
        {guidance.possibilities.length > 0 ? (
          <div className="astrid-rating-tip__possibilities">
            <div className="astrid-rating-tip__label">{t("Could be issued by")}</div>
            {guidance.possibilities.map((detail) => (
              <div
                key={`${detail.system}-${detail.classification}`}
                className="astrid-rating-tip__possibility"
              >
                <div className="astrid-rating-tip__authority">{detailHeading(detail)}</div>
                <DetailBody detail={detail} />
              </div>
            ))}
          </div>
        ) : null}
      </div>
    );
  }
  if (guidance.status === "unrecognised" || !guidance.rating) {
    return (
      <div className="astrid-rating-tip">
        <div className="astrid-rating-tip__heading">{original}</div>
        <div className="astrid-rating-tip__meta">{t("Unrecognised rating")}</div>
        <p className="astrid-rating-tip__summary">
          {t(
            "Astrid doesn't have guidance for this rating. It may come from a classification system Astrid doesn't cover, or the title may not be rated.",
          )}
        </p>
      </div>
    );
  }
  const detail = guidance.rating;
  return (
    <div className="astrid-rating-tip">
      <div className="astrid-rating-tip__heading">
        <span>{original}</span>
        <span className="astrid-rating-tip__country">{` · ${detail.country}`}</span>
      </div>
      <div className="astrid-rating-tip__meta">{authorityLine(detail)}</div>
      <DetailBody detail={detail} />
    </div>
  );
}

/** A screen-reader description mirroring the visual tooltip. */
export function contentRatingAccessibleLabel(
  rating: string,
  guidance?: ContentRatingGuidancePayload,
): string {
  const original = guidance?.original || rating;
  if (!guidance) {
    return t("{rating}. No classification guidance is available for this rating.", {
      rating: original,
    });
  }
  if (guidance.status === "ambiguous") {
    const intro = t(
      "{rating}. Rating system not specified. This rating is used by more than one classification system.",
      { rating: original },
    );
    if (guidance.possibilities.length === 0) return intro;
    const possibilities = guidance.possibilities
      .map((detail) => detailAccessibleText(detail))
      .join(" ");
    return `${intro} ${t("Could be issued by")}: ${possibilities}`;
  }
  if (guidance.status === "unrecognised" || !guidance.rating) {
    return t("{rating}. Unrecognised rating. Astrid doesn't have guidance for this rating.", {
      rating: original,
    });
  }
  const detail = guidance.rating;
  return [
    `${original} · ${detail.country}`,
    authorityLine(detail),
    detail.summary,
    detail.guidance,
    detail.restriction,
    enforcementLabel(detail.enforcement),
  ]
    .filter(Boolean)
    .join(" ");
}

export function ContentRatingBadge({
  rating,
  guidance,
  className,
  style,
  focusable = true,
}: {
  rating: string;
  guidance?: ContentRatingGuidancePayload;
  className?: string;
  style?: CSSProperties;
  /** Poster badges sit inside the card's open button, so they stay
   * mouse-hoverable without adding a nested tab stop. */
  focusable?: boolean;
}) {
  return (
    <Tooltip content={<ContentRatingTooltip rating={rating} guidance={guidance} />}>
      <span
        className={className}
        style={style}
        tabIndex={focusable ? 0 : undefined}
        aria-label={contentRatingAccessibleLabel(rating, guidance)}
      >
        {rating}
      </span>
    </Tooltip>
  );
}
