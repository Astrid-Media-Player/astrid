import { useState } from "react";
import { Skeleton } from "../../components/common/Skeleton";
import { Commands, Events } from "../../bridge/types";
import type {
  CommandName,
  DownloadQuality,
  DownloadRecord,
  DownloadRefusal,
  DownloadsCapabilityState,
  DownloadSubscriptionPayload,
  DownloadsLibraryState,
  DownloadSubscriptionUpdateRequest,
} from "../../bridge/types";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useCommandState } from "../../hooks/useCommandState";
import { useBridge } from "../../app/BridgeContext";
import { Icon } from "../../components/common/Icon";
import { StateView } from "../home/HomeScreen";
import { t } from "../../i18n";

/**
 * The Downloads page.
 *
 * The sidebar always offers this destination. The page shows the local
 * download library — including items that remain playable when the server is
 * unreachable or downloads are turned off — alongside the server's capability
 * answer and the device's series monitors. Every action is a typed bridge
 * command; React draws native decisions and never calls Silo itself.
 */
export function DownloadsScreen() {
  const bridge = useBridge();
  const capability = useCommandState<DownloadsCapabilityState>(Commands.downloadsCapability);
  const library = useCommandState<DownloadsLibraryState>(Commands.downloadsLibrary);
  const [actionError, setActionError] = useState<string | null>(null);
  const state = capability.data;
  const entries = library.data?.entries ?? [];
  const subscriptions = library.data?.subscriptions ?? [];
  useBridgeEvent<DownloadsCapabilityState>(Events.downloadsCapabilityChanged, capability.replace);
  useBridgeEvent<DownloadsLibraryState>(Events.downloadsLibraryChanged, library.replace);

  const runLibraryCommand = (command: CommandName, payload: unknown) => {
    setActionError(null);
    void bridge
      .send<DownloadsLibraryState | void>(command, payload)
      .then((result) => {
        if (result && typeof result === "object") library.replace(result);
      })
      .catch((error: unknown) => {
        setActionError(error instanceof Error ? error.message : t("The download action failed."));
      });
  };

  if (capability.error && entries.length === 0) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader state={library.data} />
        <StateView
          icon="download"
          title={t("Downloads aren't available right now")}
          detail={t(
            "Astrid couldn't check whether downloads are available on this server. Check that the server is reachable, then try again.",
          )}
          retry={capability.reload}
        />
      </div>
    );
  }
  if (
    (capability.loading && !state) ||
    (library.loading && !library.data) ||
    state?.reason === "unknown"
  ) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader state={library.data} />
        <DownloadsSkeleton />
      </div>
    );
  }

  const serverAvailable = state?.availability === "available";
  if (entries.length === 0 && subscriptions.length === 0 && !serverAvailable) {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader state={library.data} />
        <StateView
          icon="download"
          title={t("Downloads aren't available right now")}
          detail={unavailableDetail(state?.reason)}
          retry={state?.availability === "unavailable" ? capability.reload : undefined}
        />
        {library.data?.error ? (
          <p className="astrid-downloads__notice">{library.data.error}</p>
        ) : null}
      </div>
    );
  }

  const qualityOptions = new Map(
    (state?.qualities ?? []).map((quality) => [quality.preset, quality]),
  );
  const qualityText = (preset: string) => qualityLabel(qualityOptions.get(preset) ?? { preset });
  const notice =
    actionError ??
    library.data?.error ??
    (!serverAvailable && state ? unavailableDetail(state.reason) : undefined);

  return (
    <div className="astrid-page--scroll astrid-downloads">
      <DownloadsHeader state={library.data} />
      {notice ? (
        <p className="astrid-downloads__notice" role="status">
          {notice}
        </p>
      ) : null}

      {entries.length > 0 ? (
        <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-library">
          <h3 className="astrid-downloads__heading" id="astrid-downloads-library">
            {t("On this Mac")}
          </h3>
          <ul className="astrid-downloads__list">
            {entries.map((record) => (
              <DownloadRow
                key={record.downloadID}
                record={record}
                qualityText={qualityText(record.quality)}
                onPlay={() =>
                  runLibraryCommand(Commands.downloadsPlay, { downloadID: record.downloadID })
                }
                onDelete={() =>
                  runLibraryCommand(Commands.downloadsDelete, { downloadID: record.downloadID })
                }
                onRetry={() => {
                  setActionError(null);
                  void bridge
                    .send<DownloadsLibraryState>(Commands.downloadsRetry, {
                      downloadID: record.downloadID,
                    })
                    .then((result) => library.replace(result))
                    .catch((error: unknown) =>
                      setActionError(
                        error instanceof Error ? error.message : t("The download action failed."),
                      ),
                    );
                }}
              />
            ))}
          </ul>
          {library.data && library.data.pendingProgressCount > 0 ? (
            <p className="astrid-downloads__hint">
              {t("Offline watch progress will sync when the server is reachable.")}
            </p>
          ) : null}
        </section>
      ) : null}

      {subscriptions.length > 0 ? (
        <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-monitors">
          <h3 className="astrid-downloads__heading" id="astrid-downloads-monitors">
            {t("Series monitors")}
          </h3>
          <ul className="astrid-downloads__list">
            {subscriptions.map((subscription) => (
              <SubscriptionRow
                key={subscription.subscriptionID}
                subscription={subscription}
                onToggle={() => {
                  const payload: DownloadSubscriptionUpdateRequest = {
                    subscriptionID: subscription.subscriptionID,
                    active: !subscription.active,
                  };
                  runLibraryCommand(Commands.downloadsSubscriptionUpdate, payload);
                }}
                onDelete={() =>
                  runLibraryCommand(Commands.downloadsSubscriptionDelete, {
                    subscriptionID: subscription.subscriptionID,
                  })
                }
              />
            ))}
          </ul>
        </section>
      ) : null}

      {entries.length === 0 && serverAvailable && state ? (
        <>
          <StateView
            icon="download"
            title={t("Nothing downloaded yet")}
            detail={t(
              "Open a movie, episode or series and choose Download to keep it available offline on this Mac.",
            )}
          />
          <DownloadsAvailable state={state} />
        </>
      ) : null}
    </div>
  );
}

function DownloadsHeader({ state }: { state?: DownloadsLibraryState }) {
  return (
    <header className="astrid-downloads__header">
      <h2 className="astrid-page__title">{t("Downloads")}</h2>
      {state ? (
        <p className="astrid-downloads__hint">
          {state.entries.length === 1
            ? t("{count} item · {size} used", {
                count: String(state.entries.length),
                size: formatBytes(state.profileBytes),
              })
            : t("{count} items · {size} used", {
                count: String(state.entries.length),
                size: formatBytes(state.profileBytes),
              })}
          {state.isSyncing ? ` · ${t("Updating…")}` : ""}
        </p>
      ) : null}
    </header>
  );
}

function DownloadRow({
  record,
  qualityText,
  onPlay,
  onDelete,
  onRetry,
}: {
  record: DownloadRecord;
  qualityText: string;
  onPlay: () => void;
  onDelete: () => void;
  onRetry: () => void;
}) {
  const percent =
    record.fileSize > 0
      ? Math.max(0, Math.min(100, Math.round((record.bytesDownloaded / record.fileSize) * 100)))
      : 0;
  return (
    <li className="astrid-downloads__row" data-phase={record.phase}>
      <div className="astrid-downloads__row-icon" aria-hidden="true">
        <Icon name="download" size={18} />
      </div>
      <div className="astrid-downloads__row-main">
        <div className="astrid-downloads__row-title">
          <span>{record.title}</span>
          <span className="astrid-downloads__chip">{qualityText}</span>
        </div>
        {record.subtitle ? <p className="astrid-downloads__hint">{record.subtitle}</p> : null}
        <DownloadRowStatus record={record} percent={percent} />
      </div>
      <div className="astrid-downloads__row-actions">
        {record.isPlayable ? (
          <button type="button" className="astrid-button" data-variant="primary" onClick={onPlay}>
            <Icon name="play" size={16} weight="fill" />
            {t("Play")}
          </button>
        ) : null}
        {record.phase === "failed" ? (
          <button type="button" className="astrid-button" onClick={onRetry}>
            <Icon name="refresh" size={16} />
            {t("Retry")}
          </button>
        ) : null}
        <button
          type="button"
          className="astrid-button"
          data-icon-only="true"
          aria-label={t("Delete download")}
          title={t("Delete download")}
          disabled={record.pendingDelete}
          onClick={onDelete}
        >
          <Icon name="trash" size={16} />
        </button>
      </div>
    </li>
  );
}

function DownloadRowStatus({ record, percent }: { record: DownloadRecord; percent: number }) {
  if (record.phase === "preparing" || record.preparationState) {
    return (
      <div className="astrid-downloads__status">
        <span>{preparationLabel(record)}</span>
        {typeof record.preparationProgress === "number" ? (
          <div
            className="astrid-downloads__progress"
            role="progressbar"
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={Math.round(record.preparationProgress * 100)}
          >
            <span style={{ width: `${Math.round(record.preparationProgress * 100)}%` }} />
          </div>
        ) : null}
      </div>
    );
  }
  if (record.phase === "downloading" || record.phase === "waiting") {
    return (
      <div className="astrid-downloads__status">
        <span>
          {record.phase === "waiting"
            ? t("Waiting to download")
            : t("Downloading… {percent}%", { percent: String(percent) })}
        </span>
        <div
          className="astrid-downloads__progress"
          role="progressbar"
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={percent}
        >
          <span style={{ width: `${percent}%` }} />
        </div>
        <span className="astrid-downloads__hint">
          {formatBytes(record.bytesDownloaded)} / {formatBytes(record.fileSize)}
        </span>
      </div>
    );
  }
  if (record.phase === "failed") {
    return (
      <p className="astrid-downloads__row-error">
        {record.errorMessage || t("The download failed.")}
      </p>
    );
  }
  if (record.phase === "revoked" || record.pendingDelete) {
    return <p className="astrid-downloads__hint">{t("Removing…")}</p>;
  }
  if (record.phase === "orphaned") {
    return <p className="astrid-downloads__hint">{t("No longer listed on the server")}</p>;
  }
  return (
    <p className="astrid-downloads__hint">
      {record.fileSize > 0
        ? t("Available offline · {size}", { size: formatBytes(record.fileSize) })
        : t("Available offline")}
    </p>
  );
}

function preparationLabel(record: DownloadRecord): string {
  switch (record.preparationState) {
    case "queued":
      return record.preparationQueuePosition
        ? t("Waiting in Silo's preparation queue (position {position})", {
            position: String(record.preparationQueuePosition),
          })
        : t("Waiting in Silo's preparation queue");
    case "paused":
      return t("Preparation paused by your server admin");
    case "retrying":
      return t("Silo is retrying preparation");
    case "running":
      return typeof record.preparationProgress === "number"
        ? t("Preparing… {percent}%", {
            percent: String(Math.round(record.preparationProgress * 100)),
          })
        : t("Preparing…");
    default:
      return t("Preparing…");
  }
}

function SubscriptionRow({
  subscription,
  onToggle,
  onDelete,
}: {
  subscription: DownloadSubscriptionPayload;
  onToggle: () => void;
  onDelete: () => void;
}) {
  const title = subscription.seriesTitle || subscription.seriesID;
  return (
    <li className="astrid-downloads__row">
      <div className="astrid-downloads__row-main">
        <div className="astrid-downloads__row-title">
          <span>{title}</span>
          <span className="astrid-downloads__chip">{monitorModeLabel(subscription.mode)}</span>
        </div>
        <p className="astrid-downloads__hint">
          {subscription.active ? t("Monitoring new episodes") : t("Paused")}
        </p>
      </div>
      <div className="astrid-downloads__row-actions">
        <button type="button" className="astrid-button" onClick={onToggle}>
          {subscription.active ? t("Pause") : t("Resume")}
        </button>
        <button
          type="button"
          className="astrid-button"
          data-icon-only="true"
          aria-label={t("Delete monitor")}
          title={t("Delete monitor")}
          onClick={onDelete}
        >
          <Icon name="trash" size={16} />
        </button>
      </div>
    </li>
  );
}

export function monitorModeLabel(mode: string): string {
  switch (mode) {
    case "all":
      return t("All episodes");
    case "future":
      return t("Future episodes");
    case "latest_season":
      return t("Latest season");
    case "specific_seasons":
      return t("Selected seasons");
    default:
      return mode;
  }
}

function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return t("0 MB");
  const units = ["B", "KB", "MB", "GB", "TB"];
  let value = bytes;
  let index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index += 1;
  }
  const digits = value >= 10 || index === 0 ? 0 : 1;
  return `${value.toFixed(digits)} ${units[index]}`;
}

/** The friendly explanation for a reason the server gave. */
export function unavailableDetail(reason: DownloadRefusal | undefined): string {
  switch (reason) {
    case "serverDisabled":
      return t(
        "Downloads are turned off on this server. If you'd expect to download, ask your server admin to enable this for you.",
      );
    case "accountNotAllowed":
      return t(
        "Downloads are turned on for this server, but this profile isn't allowed to download.",
      );
    case "unsupported":
      return t(
        "This server doesn't offer downloads. Update your server to download titles for offline viewing.",
      );
    case "operationUnavailable":
      return t("This server cannot create that kind of download right now.");
    case "mediaNotSupported":
      return t("This kind of item cannot be downloaded.");
    case "noFile":
      return t("This item has no file this profile can open.");
    case "unknown":
      return t("Downloads for this item aren't known yet.");
    case "qualityUnavailable":
      return t("This profile's quality limit is below the available download quality.");
    default:
      return t(
        "Astrid couldn't check whether downloads are available on this server. Check that the server is reachable, then try again.",
      );
  }
}

/** The label for a quality preset, from the limits the server reports. */
export function qualityLabel({ preset, bitrateKbps, maxHeight }: DownloadQuality): string {
  if (preset === "original") return t("Original");
  if (!bitrateKbps) return preset;
  const bitrate = bitrateKbps / 1000;
  return maxHeight
    ? t("{bitrate} Mbps · up to {height}p", { bitrate, height: maxHeight })
    : t("{bitrate} Mbps", { bitrate });
}

function DownloadsAvailable({ state }: { state: DownloadsCapabilityState }) {
  const features: { key: string; enabled: boolean }[] = [
    { key: "Download whole seasons", enabled: state.canDownloadSeasons },
    { key: "Keep series downloaded automatically", enabled: state.canMonitorSeries },
    { key: "Download movies and episodes", enabled: state.canDownload },
  ];
  const offered = features.filter((feature) => feature.enabled);
  return (
    <>
      <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-quality">
        <h3 className="astrid-downloads__heading" id="astrid-downloads-quality">
          {t("Available quality")}
        </h3>
        <ul className="astrid-downloads__list">
          {state.qualities.map((quality) => (
            <li key={quality.preset} className="astrid-downloads__item">
              <Icon name="download" size={15} />
              <span>{qualityLabel(quality)}</span>
            </li>
          ))}
        </ul>
      </section>
      {offered.length > 0 ? (
        <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-features">
          <h3 className="astrid-downloads__heading" id="astrid-downloads-features">
            {t("What this server supports")}
          </h3>
          <ul className="astrid-downloads__list">
            {offered.map((feature) => (
              <li key={feature.key} className="astrid-downloads__item">
                <Icon name="checkCircle" size={15} />
                <span>{t(feature.key)}</span>
              </li>
            ))}
          </ul>
        </section>
      ) : null}
    </>
  );
}

function DownloadsSkeleton() {
  return (
    <div
      className="astrid-downloads__skeleton"
      role="status"
      aria-busy="true"
      aria-label={t("Loading…")}
    >
      <Skeleton width="30%" height={18} />
      <Skeleton width="55%" height={14} />
      <Skeleton width="45%" height={14} />
    </div>
  );
}
