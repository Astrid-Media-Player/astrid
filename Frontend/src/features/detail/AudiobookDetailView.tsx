import { ContextMenu, type ContextMenuItem } from "../../components/menus/ContextMenu";
import { useState } from "react";
import { errorMessage } from "../../bridge/client";
import { ExpandableText } from "../../components/common/ExpandableText";
import { Tooltip } from "../../components/common/Tooltip";
import { useBridge } from "../../app/BridgeContext";
import { Commands, type AudiobookDetail, type TitleDetailPayload } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useArtworkImage } from "../../components/media/ArtworkUpdates";
import { t, formatCount } from "../../i18n";
import { formatTime } from "../../utils";

export function chapterMenuItems(resumable: boolean, unavailable: boolean): ContextMenuItem[] {
  const items: ContextMenuItem[] = [];
  if (resumable)
    items.push({ id: "resume", icon: "play", label: t("Resume Chapter"), disabled: unavailable });
  items.push(
    {
      id: "play",
      icon: resumable ? "restart" : "play",
      label: resumable ? t("Play from Beginning") : t("Play Chapter"),
      disabled: unavailable,
    },
    { id: "title", icon: "copy", label: t("Copy Chapter Title"), separatorBefore: true },
    { id: "timestamp", icon: "timestamp", label: t("Copy Timestamp") },
  );
  return items;
}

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
  const [starting, setStarting] = useState(false);
  const [failure, setFailure] = useState<string>();
  const unavailable = offline || !book.playable || starting;
  const play = (chapterIndex?: number, resumeChapter?: boolean) => {
    if (unavailable) return;
    setFailure(undefined);
    setStarting(true);
    void bridge
      .send(Commands.playbackStartItem, { itemID: detail.id, chapterIndex, resumeChapter })
      .catch((error) => setFailure(errorMessage(error, t("Could not play this audiobook."))))
      .finally(() => setStarting(false));
  };
  const chapterAction = (chapterIndex: number, action: string) => {
    if (action === "play" || action === "resume") {
      play(chapterIndex, action === "resume");
    } else if (action === "title" || action === "timestamp") {
      void bridge
        .send(Commands.copyChapter, { itemID: detail.id, chapterIndex, field: action })
        .catch(() => setFailure(t("Could not copy chapter information.")));
    }
  };
  const label = book.hasResume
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
          <Tooltip label={detail.title}>
            <h1 className="astrid-detail__title">{detail.title}</h1>
          </Tooltip>
          <div className="astrid-book-credits">
            {book.authors.length > 0 && <strong>{book.authors.join(", ")}</strong>}
            {book.narrators.length > 0 && (
              <span>{t("Narrated by {names}", { names: book.narrators.join(", ") })}</span>
            )}
          </div>
          <div className="astrid-detail__facts">
            {[book.series, detail.year, ...detail.genres, book.publisher, book.durationLabel]
              .filter(Boolean)
              .join(" · ")}
          </div>
          <div className="astrid-detail__actions">
            <Button
              variant="primary"
              busyLabel={starting ? t("Loading audiobook…") : undefined}
              icon="play"
              iconWeight="fill"
              disabled={unavailable}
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
          {failure && <p role="alert">{failure}</p>}
          {offline ? (
            <p role="status">{t("Offline. This book isn’t downloaded.")}</p>
          ) : (
            !book.playable && <p role="status">{t("This audiobook is unavailable.")}</p>
          )}
          {book.remainingLabel && (
            <span className="astrid-book-remaining">
              {t("{time} left", { time: book.remainingLabel })}
            </span>
          )}
          {book.narrations.map((other) => (
            <Button key={other.id} onClick={() => openTitle(other.id)}>
              {t("Listen with {names}", { names: other.names.join(", ") })}
            </Button>
          ))}
          {detail.overview && (
            <ExpandableText className="astrid-detail__overview" text={detail.overview} lines={3} />
          )}
        </div>
      </div>
      <section aria-labelledby="book-chapters">
        <div className="astrid-book-heading">
          <h2 id="book-chapters" className="astrid-detail__section-title">
            {t("Chapters")}
          </h2>
          {current !== undefined && (
            <span>
              {t("{number} of {total}", {
                number: formatCount(current + 1),
                total: formatCount(book.chapters.length),
              })}
            </span>
          )}
        </div>
        {book.chapters.length === 0 && (
          <p className="astrid-book-remaining">{t("No chapters available.")}</p>
        )}
        {book.chapters.map((chapter, index) => {
          const active = index === current;
          const completed = current === undefined ? detail.isFullyWatched : index < current;
          const name = chapter.title || t("Chapter {number}", { number: formatCount(index + 1) });
          return (
            <ContextMenu
              key={chapter.start}
              items={chapterMenuItems(active && book.hasResume, unavailable)}
              onSelect={(action) => chapterAction(index, action)}
            >
              {(expanded) => (
                <button
                  type="button"
                  className="astrid-book-row"
                  aria-haspopup="menu"
                  aria-expanded={expanded}
                  aria-current={active || undefined}
                  aria-disabled={unavailable || undefined}
                  onClick={() => play(index)}
                  title={name}
                >
                  <span className="astrid-book-index">
                    {active ? (
                      <Icon name="volumeHigh" label={t("Current chapter")} />
                    ) : completed ? (
                      <Icon name="check" label={t("Finished")} />
                    ) : (
                      formatCount(index + 1)
                    )}
                  </span>
                  <span className="astrid-book-chapter">
                    <span className="astrid-book-name">{name}</span>
                    {active && book.chapterProgress !== undefined && (
                      <span className="astrid-detail__resume-progress" aria-hidden="true">
                        <span style={{ width: `${book.chapterProgress * 100}%` }} />
                      </span>
                    )}
                  </span>
                  {active && book.chapterElapsed !== undefined && (
                    <span className="astrid-book-elapsed">
                      {t("{time} elapsed", { time: formatTime(book.chapterElapsed) })}
                    </span>
                  )}
                  <small>{chapter.duration !== undefined && formatTime(chapter.duration)}</small>
                </button>
              )}
            </ContextMenu>
          );
        })}
      </section>
    </div>
  );
}
