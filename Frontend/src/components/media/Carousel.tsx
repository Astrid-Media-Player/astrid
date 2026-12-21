import type { ReactNode } from "react";
import { t } from "../../i18n";

export interface CarouselProps<T> {
  items: readonly T[];
  title?: string;
  /** The stable key for an item. */
  itemKey: (item: T) => string;
  /** Renders one card. */
  renderItem: (item: T) => ReactNode;
  /** An optional "See all" action for the row. */
  onSeeAll?: () => void;
  /** Trailing badge count, shown beside the title. */
  count?: number;
}

/**
 * A horizontal strip of cards (the native `HorizontalStrip`): the row title
 * with an optional "See all", and a scrollable, snapping track of cards.
 */
export function Carousel<T>({
  items,
  title,
  itemKey,
  renderItem,
  onSeeAll,
  count,
}: CarouselProps<T>) {
  return (
    <section className="astrid-carousel" aria-label={title}>
      {title ? (
        <header className="astrid-carousel__header">
          <h2 className="astrid-carousel__title">{title}</h2>
          {count !== undefined ? <span className="astrid-carousel__count">{count}</span> : null}
          {onSeeAll ? (
            <button
              className="astrid-button"
              data-variant="subtle"
              data-size="sm"
              onClick={onSeeAll}
            >
              {t("See all")}
            </button>
          ) : null}
        </header>
      ) : null}
      <div className="astrid-carousel__track">
        {items.map((item) => (
          <div key={itemKey(item)} className="astrid-carousel__item">
            {renderItem(item)}
          </div>
        ))}
      </div>
    </section>
  );
}
