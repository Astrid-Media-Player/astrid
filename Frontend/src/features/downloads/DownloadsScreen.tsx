import { Skeleton } from "../../components/common/Skeleton";
import { Commands, Events } from "../../bridge/types";
import type {
  DownloadQuality,
  DownloadRefusal,
  DownloadsCapabilityState,
} from "../../bridge/types";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useCommandState } from "../../hooks/useCommandState";
import { Icon } from "../../components/common/Icon";
import { StateView } from "../home/HomeScreen";
import { t } from "../../i18n";

/**
 * The Downloads page.
 *
 * The sidebar always offers this destination. Whether Silo actually offers
 * downloads is a server capability the native side reads
 * (`downloads.capability` → `getDownloadCapability`), because a server may
 * switch downloads off, allow them only for some accounts, or not serve the
 * downloads API at all. This page draws that answer: the available quality
 * presets and features when downloads are on, and a friendly explanation when
 * they are not.
 */
export function DownloadsScreen() {
  const capability = useCommandState<DownloadsCapabilityState>(Commands.downloadsCapability);
  const state = capability.data;
  useBridgeEvent<DownloadsCapabilityState>(Events.downloadsCapabilityChanged, capability.replace);

  if (capability.error) {
    // The bridge itself failed (not a Silo refusal, which the native side
    // folds into the `unavailable` state): say so in the same friendly way.
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader />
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
  // A profile or server change forgets the old answer before the new one lands.
  if ((capability.loading && !state) || state?.reason === "unknown") {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader />
        <DownloadsSkeleton />
      </div>
    );
  }
  if (!state) {
    return null;
  }

  if (state.availability === "available") {
    return (
      <div className="astrid-page--scroll astrid-downloads">
        <DownloadsHeader />
        <DownloadsAvailable state={state} />
      </div>
    );
  }

  return (
    <div className="astrid-page--scroll astrid-downloads">
      <DownloadsHeader />
      <StateView
        icon="download"
        title={t("Downloads aren't available right now")}
        detail={unavailableDetail(state.reason)}
        retry={state.availability === "unavailable" ? capability.reload : undefined}
      />
    </div>
  );
}

function DownloadsHeader() {
  return (
    <header className="astrid-downloads__header">
      <h2 className="astrid-page__title">{t("Downloads")}</h2>
    </header>
  );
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
