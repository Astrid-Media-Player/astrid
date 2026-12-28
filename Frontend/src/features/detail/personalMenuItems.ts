import type { PersonalSupport, TitleDetailPayload } from "../../bridge/types";
import type { ContextMenuItem } from "../../components/menus/ContextMenu";
import { t } from "../../i18n";

/** Silo stores 1 to 10 and every client shows five stars with halves. */
export function ratingLabel(rating: number): string {
  return t("{stars} out of 5", { stars: rating / 2 });
}

/** The rating and Not Interested entries of a title's menu. */
export function personalMenuItems(
  detail: Pick<TitleDetailPayload, "kind" | "viewerState">,
  support: PersonalSupport | undefined,
): ContextMenuItem[] {
  const { rating, isNotInterested } = detail.viewerState;
  const items: ContextMenuItem[] = [];
  if (detail.kind === "series" && support?.shuffle?.includes("series")) {
    items.push({ id: "shuffle", label: t("Shuffle Episodes"), icon: "shuffle" });
  }
  if (support?.ratings) {
    items.push({
      id: "rate",
      label: rating ? t("Your Rating: {rating}", { rating: ratingLabel(rating) }) : t("Rate"),
      icon: "star",
      iconFilled: Boolean(rating),
      submenu: {
        items: [
          ...Array.from({ length: 10 }, (_, index) => 10 - index).map((value) => ({
            id: `rate:${value}`,
            label: ratingLabel(value),
            icon: value === rating ? ("checkCircle" as const) : ("star" as const),
          })),
          ...(rating
            ? [
                {
                  id: "rate:0",
                  label: t("Remove Rating"),
                  icon: "trash" as const,
                  destructive: true,
                  separatorBefore: true,
                },
              ]
            : []),
        ],
      },
    });
  }
  if (support?.notInterested && (detail.kind === "movie" || detail.kind === "series")) {
    items.push({
      id: "notInterested",
      label: isNotInterested ? t("Recommend This Again") : t("Not Interested"),
      icon: "eyeSlash",
      iconFilled: isNotInterested,
    });
  }
  return items;
}
