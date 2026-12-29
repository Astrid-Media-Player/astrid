import { useBridge } from "../../app/BridgeContext";
import { Commands, type AudiobookDetail, type TitleDetailPayload } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useArtworkImage } from "../../components/media/ArtworkUpdates";
import { t, formatCount } from "../../i18n";
import { formatTime } from "../../utils";

export function AudiobookDetailView({
  detail,
  book,
  openTitle,
  setFavorite,
  setWatched,
  offline,
}: {
  detail: TitleDetailPayload;
  book: AudiobookDetail;
  openTitle: (id: string) => void;
  setFavorite: (value: boolean) => void;
  setWatched: (value: boolean) => void;
  offline: boolean;
}) {
  const bridge = useBridge();
  const cover = useArtworkImage(detail.id, "poster", detail.posterURL);
  const favorite = detail.viewerState.isFavorite;
  const current = book.currentChapter;
  const play = (chapterIndex?: number) => {
    void bridge
      .send(Commands.playbackStartItem, { itemID: detail.id, chapterIndex })
      .catch(() => {});
  };
  const label =
    book.position !== undefined
      ? current !== undefined
        ? t("Resume chapter {number}", { number: formatCount(current + 1) })
        : t("Resume")
      : detail.isFullyWatched
        ? t("Play again")
        : t("Play");
  return (
    <div className="astrid-detail astrid-book">
      <div className="astrid-detail__body">
        <div className="astrid-detail__poster">
          <Icon name="audiobook" size={48} />
          <ArtworkImage
            src={cover.src}
            imageKey={cover.key}
            kind="poster"
            mediaID={detail.id}
            alt=""
          />
        </div>
        <div className="astrid-detail__meta">
          <h1 className="astrid-detail__title">{detail.title}</h1>
          {book.authors.length > 0 && <strong>{book.authors.join(", ")}</strong>}
          {book.narrators.length > 0 && (
            <div>{t("Narrated by {names}", { names: book.narrators.join(", ") })}</div>
          )}
          {book.narrations.map((other) => (
            <Button key={other.id} onClick={() => openTitle(other.id)}>
              {t("Listen with {names}", { names: other.names.join(", ") })}
            </Button>
          ))}
          <div className="astrid-detail__facts">
            {[
              book.series,
              detail.year,
              ...detail.genres,
              book.publisher,
              book.duration ? formatTime(book.duration) : undefined,
            ]
              .filter(Boolean)
              .join(" · ")}
          </div>
          <div className="astrid-detail__actions">
            <Button
              variant="primary"
              icon="play"
              iconWeight="fill"
              disabled={offline || !book.playable}
              onClick={() => play()}
            >
              {label}
            </Button>
            <Button
              icon="heart"
              iconWeight={favorite ? "fill" : "regular"}
              aria-label={favorite ? t("Remove from Favourites") : t("Add to Favourites")}
              disabled={offline}
              onClick={() => setFavorite(!favorite)}
            />
            <Button
              icon="checkCircle"
              iconWeight={detail.isFullyWatched ? "fill" : "regular"}
              aria-label={detail.isFullyWatched ? t("Mark as unfinished") : t("Mark as finished")}
              disabled={offline}
              onClick={() => setWatched(!detail.isFullyWatched)}
            />
          </div>
          {offline ? (
            <p role="status">{t("Offline. This book isn’t downloaded.")}</p>
          ) : (
            !book.playable && <p role="status">{t("This audiobook is unavailable.")}</p>
          )}
          {detail.overview && <p className="astrid-detail__overview">{detail.overview}</p>}
          {book.remaining !== undefined && (
            <span>{t("{time} left", { time: formatTime(book.remaining) })}</span>
          )}
        </div>
      </div>
      {book.chapters.length > 0 && (
        <section>
          <h2 className="astrid-detail__section-title">{t("Chapters")}</h2>
          {book.chapters.map((chapter, index) => (
            <button
              type="button"
              className="astrid-book-row"
              key={chapter.start}
              aria-current={index === current || undefined}
              disabled={offline || !book.playable}
              onClick={() => play(index)}
            >
              {index === current ? (
                <Icon name="audiobook" />
              ) : (
                <span>{formatCount(index + 1)}</span>
              )}
              <span>
                {chapter.title || t("Chapter {number}", { number: formatCount(index + 1) })}
              </span>
              {chapter.duration !== undefined && <small>{formatTime(chapter.duration)}</small>}
            </button>
          ))}
        </section>
      )}
    </div>
  );
}
