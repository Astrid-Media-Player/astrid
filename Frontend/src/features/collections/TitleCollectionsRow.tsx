import { EpisodeLineTooltip } from "../../components/media/EpisodeLineTooltip";
import { Commands } from "../../bridge/types";
import type {
  CatalogCardPayload,
  ServerCollectionPayload,
  TitleCollectionsState,
} from "../../bridge/types";
import { useCommandState } from "../../hooks/useCommandState";
import { Icon } from "../../components/common/Icon";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useArtworkImage } from "../../components/media/ArtworkUpdates";
import { t } from "../../i18n";
import { countLabel, type CollectionOpenTarget } from "./CollectionsScreen";
import { CollectionPlaceholder } from "./CollectionPlaceholder";
import { useAppearance } from "../../appearance";
import {
  SPOILER_IMAGE_CLASS,
  cardEpisodeWatchState,
  episodeSpoilerPrefs,
  hidesEpisodeImage,
} from "../../episodeSpoilers";

/**
 * The title page's "Also in" row (`listCatalogItemCollections`): the manual
 * and synced collections, server and personal, that hold this title. When
 * one collection holds it alone, the collection's other titles are offered
 * beneath the card instead of the card itself (the contract's
 * `preview_items`).
 */
export function TitleCollectionsRow({
  itemID,
  openCollection,
  openTitle,
}: {
  itemID: string;
  openCollection: (target: CollectionOpenTarget) => void;
  openTitle: (itemID: string) => void;
}) {
  const command = useCommandState<TitleCollectionsState>(
    Commands.titleCollections,
    { itemID },
    itemID,
  );
  const state = command.data;
  if (!state || state.loading !== "loaded") {
    return null;
  }
  if (state.collections.length === 0) {
    return null;
  }
  const single = state.collections.length === 1 ? state.collections[0] : undefined;
  return (
    <section className="astrid-title-collections" aria-label={t("Also in")}>
      <h2 className="astrid-detail__section-title">{t("Also in")}</h2>
      <div className="astrid-title-collections__cards">
        {state.collections.map((collection) => (
          <CollectionChip
            key={`${collection.id}-${collection.libraryID ?? ""}`}
            collection={collection}
            onOpen={() =>
              openCollection({
                id: collection.id,
                source: collection.libraryID ? "library" : "user",
                title: collection.title,
              })
            }
          />
        ))}
      </div>
      {single && state.previewItems.length > 0 ? (
        <div className="astrid-title-collections__preview">
          <h3 className="astrid-title-collections__preview-heading">
            {t("More from {collection}", { collection: single.title })}
          </h3>
          <div className="astrid-grid">
            {state.previewItems.map((card) => (
              <PreviewTitleCard key={card.id} card={card} onOpen={() => openTitle(card.id)} />
            ))}
          </div>
        </div>
      ) : null}
    </section>
  );
}

/** A title in a collection's preview: a confirmed artwork change for that
 * item swaps its poster in place. */
function PreviewTitleCard({ card, onOpen }: { card: CatalogCardPayload; onOpen: () => void }) {
  const appearance = useAppearance();
  const poster = useArtworkImage(card.id, "poster", card.posterURL);
  const hideStill =
    card.kind === "episode" &&
    hidesEpisodeImage(
      episodeSpoilerPrefs(appearance),
      cardEpisodeWatchState(card),
      card.posterIsEpisodeStill,
    );
  return (
    <EpisodeLineTooltip shown={card.compactSubtitle ?? card.subtitle} full={card.subtitle}>
      <button
        type="button"
        className="astrid-collection-card"
        aria-label={
          card.compactSubtitle
            ? [card.headline, card.subtitle].filter(Boolean).join(", ")
            : undefined
        }
        onClick={onOpen}
      >
        <span className="astrid-collection-card__poster">
          {poster.src ? (
            <ArtworkImage
              src={poster.src}
              imageKey={poster.key}
              className={hideStill ? SPOILER_IMAGE_CLASS : undefined}
              alt=""
              loading="lazy"
              draggable={false}
            />
          ) : (
            <span className="astrid-collection-card__fallback" aria-hidden="true">
              <Icon name="movies" size={20} />
            </span>
          )}
        </span>
        <span className="astrid-collection-card__title">{card.headline}</span>
        {card.subtitle ? (
          <span className="astrid-collection-card__count">
            {card.compactSubtitle ?? card.subtitle}
          </span>
        ) : null}
      </button>
    </EpisodeLineTooltip>
  );
}

function CollectionChip({
  collection,
  onOpen,
}: {
  collection: ServerCollectionPayload;
  onOpen: () => void;
}) {
  return (
    <button type="button" className="astrid-title-collections__chip" onClick={onOpen}>
      <span className="astrid-title-collections__chip-poster">
        {collection.posterURL ? (
          <ArtworkImage src={collection.posterURL} alt="" loading="lazy" draggable={false} />
        ) : (
          <CollectionPlaceholder name={collection.title} showGlyph={false} />
        )}
      </span>
      <span className="astrid-title-collections__chip-copy">
        <strong>{collection.title}</strong>
        <small>{countLabel(collection.itemCount)}</small>
      </span>
    </button>
  );
}
