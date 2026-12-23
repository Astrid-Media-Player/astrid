import { useEffect, useId, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import type { DownloadQualityChoice } from "../../bridge/types";
import { isBridgeError } from "../../bridge/client";
import { Icon } from "../../components/common/Icon";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { t } from "../../i18n";
import {
  estimatedDownloadSize,
  formatBytes,
  qualityDetail,
  qualityLabel,
} from "./downloadFormatting";
import { downloadTerminology, type DownloadTerminology } from "./libraryTerminology";

export interface DownloadDialogSeasonOption {
  seasonNumber: number;
  label: string;
  episodeCount?: number;
}

export interface DownloadDialogTarget {
  /** The loaded title model the bridge command resolves against. */
  itemID: string;
  kind: "movie" | "episode" | "series" | "season";
  title: string;
  subtitle?: string;
  /** Set only when downloading one episode row from a series/season page. */
  episodeID?: string;
  /** Initial season selection when opened from a season card. */
  seasonNumber?: number;
  /** Present for a series page: the dialog can download the whole show or one season. */
  seasons?: DownloadDialogSeasonOption[];
  runtimeSeconds?: number;
  posterURL?: string;
}

export interface DownloadDialogChoice {
  quality: string;
  seasonNumber?: number;
  episodeID?: string;
}

export function DownloadDialog({
  target,
  qualityChoices,
  terminology: terminologyProp,
  onClose,
  onConfirm,
}: {
  target: DownloadDialogTarget;
  /** Every server preset in order, including disabled choices with a reason. */
  qualityChoices: DownloadQualityChoice[];
  /** The profile's playback quality ceiling, when known. */
  playbackCeiling?: number;
  /** The title's highest readable source height, when known. */
  maxSourceHeight?: number;
  /** The profile's library names for movies and shows. */
  terminology?: DownloadTerminology;
  onClose: () => void;
  onConfirm: (choice: DownloadDialogChoice) => Promise<void>;
}) {
  const terminology = terminologyProp ?? downloadTerminology();
  const dialogRef = useRef<HTMLDivElement>(null);
  const titleID = useId();
  const [quality, setQuality] = useState(
    () => qualityChoices.find((choice) => choice.available)?.preset ?? "",
  );
  const canChooseScope =
    target.seasons !== undefined &&
    target.seasons.length > 0 &&
    (target.kind === "series" || target.kind === "season");
  const [scope, setScope] = useState<string>(() => {
    if (!canChooseScope) return "";
    return target.seasonNumber !== undefined ? String(target.seasonNumber) : "series";
  });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [posterFailed, setPosterFailed] = useState(false);
  useFocusTrap(dialogRef);
  useEffect(() => {
    setPosterFailed(false);
  }, [target.itemID, target.episodeID, target.posterURL]);

  useEffect(() => {
    setQuality(qualityChoices.find((choice) => choice.available)?.preset ?? "");
    if (canChooseScope) {
      setScope(target.seasonNumber !== undefined ? String(target.seasonNumber) : "series");
    }
  }, [canChooseScope, qualityChoices, target]);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape" && !busy) {
        event.stopPropagation();
        onClose();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [busy, onClose]);

  const availableChoices = useMemo(
    () => qualityChoices.filter((choice) => choice.available),
    [qualityChoices],
  );
  const choices = useMemo(
    () =>
      availableChoices.map((choice) => ({
        choice,
        label: qualityLabel(choice),
        detail: qualityDetail(choice, qualityChoices, target.runtimeSeconds),
      })),
    [availableChoices, qualityChoices, target.runtimeSeconds],
  );
  const selectedChoice = qualityChoices.find((choice) => choice.preset === quality);
  const hasAvailableChoice = qualityChoices.some((choice) => choice.available);
  const selectedEstimate =
    selectedChoice?.available === true
      ? estimatedDownloadSize(selectedChoice, target.runtimeSeconds)
      : undefined;
  const isBatchTarget =
    target.kind === "series" || target.kind === "season" || target.seasons !== undefined;
  const storageSummary = (() => {
    if (isBatchTarget) return t("Storage depends on the selected episodes and quality.");
    if (selectedChoice?.preset === "original") {
      return t("Original file size is confirmed when Silo prepares the download.");
    }
    if (selectedEstimate !== undefined) {
      return t("Estimated storage: about {size}", { size: formatBytes(selectedEstimate) });
    }
    return t("Storage depends on the selected quality and runtime.");
  })();

  const confirmLabel = (() => {
    if (target.kind === "episode" || target.episodeID) return t("Download episode");
    if (target.kind === "movie") {
      return t("Download {library}", { library: terminology.movies.singular });
    }
    if (target.kind === "season") {
      if (canChooseScope && scope === "series") {
        return t("Download {library}", { library: terminology.shows.singular });
      }
      return t("Download season");
    }
    if (canChooseScope && scope === "series") {
      return t("Download {library}", { library: terminology.shows.singular });
    }
    if (canChooseScope) return t("Download season");
    return t("Download");
  })();

  const submit = () => {
    if (busy || !selectedChoice?.available) return;
    setBusy(true);
    setError(null);
    const choice: DownloadDialogChoice = { quality };
    if (target.episodeID) choice.episodeID = target.episodeID;
    if (canChooseScope && scope !== "series") {
      choice.seasonNumber = Number(scope);
    }
    void onConfirm(choice)
      .then(() => {
        setBusy(false);
        onClose();
      })
      .catch((failure: unknown) => {
        setBusy(false);
        setError(
          isBridgeError(failure)
            ? failure.message
            : t("The download could not be started. Try again."),
        );
      });
  };

  return createPortal(
    <div
      className="astrid-dialog-backdrop"
      role="presentation"
      data-open={true}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget && !busy) onClose();
      }}
    >
      <div
        ref={dialogRef}
        className="astrid-dialog astrid-download-dialog"
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleID}
      >
        <header className="astrid-download-dialog__header">
          <div className="astrid-download-dialog__hero">
            {target.posterURL && !posterFailed ? (
              <ArtworkImage
                src={target.posterURL}
                kind={target.kind === "episode" ? "still" : "poster"}
                mediaID={target.episodeID ?? target.itemID}
                className="astrid-download-dialog__poster"
                alt=""
                draggable={false}
                onError={() => setPosterFailed(true)}
              />
            ) : (
              <span className="astrid-download-dialog__poster astrid-download-dialog__poster--fallback">
                <Icon name="download" size={20} />
              </span>
            )}
            <div className="astrid-download-dialog__heading">
              <h2 className="astrid-download-dialog__title" id={titleID}>
                {t("Download options")}
              </h2>
              <p className="astrid-download-dialog__name">{target.title}</p>
              {target.subtitle ? (
                <p className="astrid-download-dialog__subtitle">{target.subtitle}</p>
              ) : null}
            </div>
          </div>
          <button
            type="button"
            className="astrid-icon-button astrid-download-dialog__close"
            aria-label={t("Close")}
            disabled={busy}
            onClick={onClose}
          >
            <Icon name="close" size={16} />
          </button>
        </header>

        <div className="astrid-download-dialog__scroll">
          {canChooseScope && target.seasons ? (
            <fieldset className="astrid-download-dialog__section">
              <legend className="astrid-download-dialog__legend">{t("What to download")}</legend>
              <div className="astrid-download-dialog__options">
                <label
                  className="astrid-download-option"
                  data-selected={scope === "series" || undefined}
                >
                  <input
                    type="radio"
                    name="download-scope"
                    value="series"
                    checked={scope === "series"}
                    disabled={busy}
                    onChange={() => setScope("series")}
                  />
                  <span className="astrid-download-option__copy">
                    <span className="astrid-download-option__label">
                      {t("Whole {library}", { library: terminology.shows.singular })}
                    </span>
                    <span className="astrid-download-option__detail">
                      {t("Every episode available on this server")}
                    </span>
                  </span>
                  <span className="astrid-download-option__check" aria-hidden="true">
                    <Icon
                      name="checkCircle"
                      size={18}
                      weight={scope === "series" ? "fill" : "regular"}
                    />
                  </span>
                </label>
                {target.seasons.map((season) => {
                  const value = String(season.seasonNumber);
                  const selected = scope === value;
                  return (
                    <label
                      key={season.seasonNumber}
                      className="astrid-download-option"
                      data-selected={selected || undefined}
                    >
                      <input
                        type="radio"
                        name="download-scope"
                        value={value}
                        checked={selected}
                        disabled={busy}
                        onChange={() => setScope(value)}
                      />
                      <span className="astrid-download-option__copy">
                        <span className="astrid-download-option__label">{season.label}</span>
                        {season.episodeCount !== undefined ? (
                          <span className="astrid-download-option__detail">
                            {t(season.episodeCount === 1 ? "{count} episode" : "{count} episodes", {
                              count: String(season.episodeCount),
                            })}
                          </span>
                        ) : null}
                      </span>
                      <span className="astrid-download-option__check" aria-hidden="true">
                        <Icon name="checkCircle" size={18} weight={selected ? "fill" : "regular"} />
                      </span>
                    </label>
                  );
                })}
              </div>
            </fieldset>
          ) : null}

          <fieldset className="astrid-download-dialog__section">
            <legend className="astrid-download-dialog__legend">{t("Download quality")}</legend>
            <div className="astrid-download-dialog__options">
              {choices.map(({ choice, label, detail }) => {
                const selected = quality === choice.preset;
                return (
                  <label
                    key={choice.preset}
                    className="astrid-download-option"
                    data-selected={selected || undefined}
                  >
                    <input
                      type="radio"
                      name="download-quality"
                      value={choice.preset}
                      checked={selected}
                      disabled={busy}
                      onChange={() => setQuality(choice.preset)}
                    />
                    <span className="astrid-download-option__copy">
                      <span className="astrid-download-option__label">{label}</span>
                      <span className="astrid-download-option__detail">{detail}</span>
                    </span>
                    <span className="astrid-download-option__check" aria-hidden="true">
                      <Icon name="checkCircle" size={18} weight={selected ? "fill" : "regular"} />
                    </span>
                  </label>
                );
              })}
            </div>
          </fieldset>
        </div>

        <footer className="astrid-download-dialog__footer">
          {selectedEstimate !== undefined ||
          selectedChoice?.preset === "original" ||
          isBatchTarget ? (
            <p className="astrid-download-dialog__estimate" role="status">
              <Icon name="folder" size={15} />
              <span>{storageSummary}</span>
            </p>
          ) : null}
          <p className="astrid-download-dialog__sizes-note">
            {t("Showing all available download sizes.")}
          </p>
          {error || !hasAvailableChoice ? (
            <p className="astrid-download-dialog__error" role="alert">
              {error ??
                t("No download quality is available for this title within the current limits.")}
            </p>
          ) : null}
          <div className="astrid-download-dialog__actions">
            <button type="button" className="astrid-button" disabled={busy} onClick={onClose}>
              {t("Cancel")}
            </button>
            <button
              type="button"
              className="astrid-button"
              data-variant="primary"
              disabled={busy || !quality || !selectedChoice?.available}
              onClick={submit}
              autoFocus
            >
              {busy ? t("Starting…") : confirmLabel}
            </button>
          </div>
        </footer>
      </div>
    </div>,
    document.body,
  );
}
