import { Skeleton } from "../../components/common/Skeleton";
import { Commands } from "../../bridge/types";
import type { DownloadsCapabilityState, DownloadsUnavailableReason } from "../../bridge/types";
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
  if (capability.loading && !state) {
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
export function unavailableDetail(reason: DownloadsUnavailableReason | undefined): string {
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

/** The human label for a documented quality preset, in the server's order. */
export function qualityLabel(preset: string): string {
  switch (preset) {
    case "original":
      return t("Original");
    case "20mbps":
      return t("20 Mbps · up to 2160p");
    case "10mbps":
      return t("10 Mbps · up to 1080p");
    case "5mbps":
      return t("5 Mbps · up to 1080p");
    case "2mbps":
      return t("2 Mbps · up to 720p");
    case "1mbps":
      return t("1 Mbps · up to 480p");
    default:
      return preset;
  }
}

function DownloadsAvailable({ state }: { state: DownloadsCapabilityState }) {
  const features: { key: string; enabled: boolean }[] = [
    { key: "Download whole seasons", enabled: state.seasonDownload },
    { key: "Keep series downloaded automatically", enabled: state.seriesMonitoring },
    { key: "Direct file delivery", enabled: state.fileDelivery },
  ];
  const offered = features.filter((feature) => feature.enabled);
  return (
    <>
      {state.qualityPresets.length === 0 ? (
        <StateView
          icon="download"
          title={t("No download quality options are available for your profile.")}
          detail={t(
            "The server has enabled downloads, but it didn't list any quality presets this profile can use. Ask your server admin to fix this.",
          )}
        />
      ) : (
        <section className="astrid-downloads__section" aria-labelledby="astrid-downloads-quality">
          <h3 className="astrid-downloads__heading" id="astrid-downloads-quality">
            {t("Available quality")}
          </h3>
          <ul className="astrid-downloads__list">
            {state.qualityPresets.map((preset) => (
              <li key={preset} className="astrid-downloads__item">
                <Icon name="download" size={15} />
                <span>{qualityLabel(preset)}</span>
              </li>
            ))}
          </ul>
        </section>
      )}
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
