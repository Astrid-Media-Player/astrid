import { useEffect, useId, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import type { DownloadQuality } from "../../bridge/types";
import { isBridgeError } from "../../bridge/client";
import { Icon } from "../../components/common/Icon";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { t } from "../../i18n";
import { qualityDetail, qualityLabel } from "./downloadFormatting";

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
  qualities,
  onClose,
  onConfirm,
}: {
  target: DownloadDialogTarget;
  qualities: DownloadQuality[];
  onClose: () => void;
  onConfirm: (choice: DownloadDialogChoice) => Promise<void>;
}) {
  const dialogRef = useRef<HTMLDivElement>(null);
  const titleID = useId();
  const [quality, setQuality] = useState(qualities[0]?.preset ?? "original");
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
  useFocusTrap(dialogRef);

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

  const choices = useMemo(
    () =>
      qualities.map((option) => ({
        option,
        label: qualityLabel(option),
        detail: qualityDetail(option, qualities, target.runtimeSeconds),
      })),
    [qualities, target.runtimeSeconds],
  );

  const confirmLabel = (() => {
    if (target.kind === "episode" || target.episodeID) return t("Download episode");
    if (target.kind === "movie") return t("Download movie");
    if (target.kind === "season") {
      if (canChooseScope && scope === "series") return t("Download series");
      return t("Download season");
    }
    if (canChooseScope && scope === "series") return t("Download series");
    if (canChooseScope) return t("Download season");
    return t("Download");
  })();

  const submit = () => {
    if (busy) return;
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
            {target.posterURL ? (
              <img className="astrid-download-dialog__poster" src={target.posterURL} alt="" />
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
                  <span className="astrid-download-option__label">{t("Whole series")}</span>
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
            {choices.map(({ option, label, detail }) => {
              const selected = quality === option.preset;
              return (
                <label
                  key={option.preset}
                  className="astrid-download-option"
                  data-selected={selected || undefined}
                >
                  <input
                    type="radio"
                    name="download-quality"
                    value={option.preset}
                    checked={selected}
                    disabled={busy}
                    onChange={() => setQuality(option.preset)}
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

        {error ? (
          <p className="astrid-download-dialog__error" role="alert">
            {error}
          </p>
        ) : null}
        <p className="astrid-download-dialog__folder">
          {t("Downloads are saved in Downloads/Astrid on this Mac.")}
        </p>
        <footer className="astrid-download-dialog__actions">
          <button type="button" className="astrid-button" disabled={busy} onClick={onClose}>
            {t("Cancel")}
          </button>
          <button
            type="button"
            className="astrid-button"
            data-variant="primary"
            disabled={busy || !quality}
            onClick={submit}
            autoFocus
          >
            {busy ? t("Starting…") : confirmLabel}
          </button>
        </footer>
      </div>
    </div>,
    document.body,
  );
}
