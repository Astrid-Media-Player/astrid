import { useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  Commands,
  type LiveTVChannel,
  type LiveTVProgram,
  type LiveTVProgramDetail,
} from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { ExpandableText } from "../../components/common/ExpandableText";
import { Icon } from "../../components/common/Icon";
import { SkeletonText } from "../../components/common/Skeleton";
import { Tooltip } from "../../components/common/Tooltip";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { ContentRatingBadge } from "../../components/media/ContentRatingBadge";
import { GenreList } from "../../components/media/GenreList";
import { useCommandState } from "../../hooks/useCommandState";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { t } from "../../i18n";
import { ChannelChip } from "./ChannelLogo";
import { dayLabel, programBadge, progressThrough, timeLeft, timeRange } from "./liveTVText";

/** Matches the `[data-closing]` transition of `.astrid-dialog`. */
const CLOSE_ANIMATION_MS = 180;

function creditRole(role: string): string {
  const roles: Record<string, string> = {
    director: t("Director"),
    actor: t("Cast"),
    guest: t("Guest"),
    writer: t("Writer"),
    presenter: t("Presenter"),
    producer: t("Producer"),
    commentator: t("Commentator"),
    composer: t("Composer"),
    editor: t("Editor"),
    adapter: t("Adapted by"),
  };
  return roles[role] ?? role;
}

/** What a programme is, when it is on, and the way to watch it. */
export function ProgramDialog({
  channel,
  program,
  nowMs,
  timeZone,
  onWatch,
  onOpenTitle,
  onClose,
}: {
  channel: LiveTVChannel;
  program: LiveTVProgram;
  nowMs: number;
  timeZone?: string;
  onWatch: () => void;
  onOpenTitle: (itemID: string) => void;
  onClose: () => void;
}) {
  const detail = useCommandState<LiveTVProgramDetail>(Commands.liveTVProgram, {
    programID: program.id,
  });
  const [open, setOpen] = useState(false);
  const [failedURL, setFailedURL] = useState<string>();
  const [closing, setClosing] = useState(false);
  const timer = useRef<number | undefined>(undefined);
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);
  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => {
      window.cancelAnimationFrame(frame);
      window.clearTimeout(timer.current);
    };
  }, []);
  /** Plays the way out, then leaves. */
  const leave = useCallback(
    (then?: () => void) => {
      if (timer.current !== undefined) return;
      setClosing(true);
      timer.current = window.setTimeout(() => {
        onClose();
        then?.();
      }, CLOSE_ANIMATION_MS);
    },
    [onClose],
  );
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      event.stopPropagation();
      leave();
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [leave]);

  const { data } = detail;
  const shown = data?.program ?? program;
  const isOn = shown.startMs <= nowMs && nowMs < shown.endMs;
  const when = [
    dayLabel(shown.startMs, nowMs, timeZone),
    timeRange(shown.startMs, shown.endMs, timeZone),
  ].join(", ");
  const credits = new Map<string, string[]>();
  for (const credit of data?.credits ?? []) {
    const role = creditRole(credit.role);
    credits.set(role, [...(credits.get(role) ?? []), credit.name]);
  }
  const mediaItemID = shown.mediaItemID;
  const left = isOn ? timeLeft(shown.endMs, nowMs) : undefined;
  const badge = programBadge(shown);
  const hasPicture = Boolean(shown.imageURL && shown.imageURL !== failedURL);
  const through = Math.round(progressThrough(shown.startMs, shown.endMs, nowMs) * 100);
  const progress = isOn ? (
    <div
      className="astrid-live-program__progress"
      role="progressbar"
      aria-label={t("Programme progress")}
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={through}
    >
      <span style={{ width: `${through}%` }} />
    </div>
  ) : null;
  return createPortal(
    <div
      className="astrid-dialog-backdrop"
      role="presentation"
      data-open={(open && !closing) || undefined}
      data-closing={closing || undefined}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) leave();
      }}
    >
      <div
        ref={dialogRef}
        className="astrid-dialog astrid-live-program"
        role="dialog"
        aria-modal="true"
        aria-label={shown.title}
      >
        {shown.imageURL && hasPicture ? (
          <div className="astrid-live-program__art">
            <ArtworkImage
              src={shown.imageURL}
              alt=""
              draggable={false}
              kind="backdrop"
              mediaID={mediaItemID ?? shown.id}
              onError={() => setFailedURL(shown.imageURL)}
            />
            <ChannelChip channel={channel} showsLogo />
            {progress}
          </div>
        ) : (
          <ChannelChip channel={channel} showsLogo />
        )}
        <Tooltip label={t("Close")}>
          <button
            type="button"
            className="astrid-settings__close astrid-dialog__close"
            aria-label={t("Close")}
            onClick={() => leave()}
          >
            <Icon name="close" size={15} />
          </button>
        </Tooltip>
        <div className="astrid-live-program__about">
          <div className="astrid-live-program__heading">
            <h2 className="astrid-dialog__title">{shown.title}</h2>
            {left ? <span className="astrid-live-program__left">{left}</span> : null}
          </div>
          {data?.episode ? <p className="astrid-live-program__episode">{data.episode}</p> : null}
          {/* The facts line of a title's own page. */}
          <div className="astrid-detail__facts">
            {badge ? <strong>{badge}</strong> : null}
            {shown.rating ? (
              <ContentRatingBadge
                rating={shown.rating}
                guidance={data?.contentRatingGuidance}
                className="astrid-detail__rating"
              />
            ) : null}
            {data?.year ? <span>{data.year}</span> : null}
            <GenreList genres={data?.genres ?? []} />
            {data?.starRating ? <span>{data.starRating}</span> : null}
          </div>
          <p className="astrid-live-program__when">{when}</p>
        </div>
        {hasPicture ? null : progress}
        {data ? (
          <>
            {data.overview ? (
              <ExpandableText
                className="astrid-live-program__overview"
                text={data.overview}
                lines={4}
              />
            ) : null}
            {credits.size > 0 ? (
              <dl className="astrid-live-program__credits">
                {Array.from(credits, ([role, names]) => (
                  <div key={role}>
                    <dt>{role}</dt>
                    <dd>{names.join(", ")}</dd>
                  </div>
                ))}
              </dl>
            ) : null}
          </>
        ) : detail.loading ? (
          <div role="status" aria-label={t("Loading programme")}>
            <SkeletonText lines={3} />
          </div>
        ) : null}
        <div className="astrid-dialog__actions">
          {mediaItemID ? (
            <Button type="button" onClick={() => leave(() => onOpenTitle(mediaItemID))}>
              {t("View title")}
            </Button>
          ) : null}
          <Button
            type="button"
            variant="primary"
            icon="play"
            iconWeight="fill"
            disabled={!channel.isPlayable}
            onClick={() => leave(onWatch)}
          >
            {isOn ? t("Watch now") : t("Watch channel")}
          </Button>
        </div>
      </div>
    </div>,
    document.body,
  );
}
