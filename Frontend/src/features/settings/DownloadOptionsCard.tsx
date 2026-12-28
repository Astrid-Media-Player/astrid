import { useState } from "react";
import { Commands } from "../../bridge/types";
import type { DownloadOptionsPayload } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useCommandState } from "../../hooks/useCommandState";
import { t } from "../../i18n";
import { ClientSwitchRow } from "./SettingsRow";

type DownloadOption = "sendsAlerts" | "usesLimitedNetworks";

export function downloadOptionLabels() {
  return [
    t("Notify me when downloads finish"),
    alertsDetail(),
    t("Download on hotspots and in Low Data Mode"),
    limitedNetworksDetail(),
  ] as const;
}

function alertsDetail() {
  return t(
    "Show a notification when downloads finish or fail while you’re using another app. Titles aren’t shown.",
  );
}

function limitedNetworksDetail() {
  return t(
    "When off, downloads wait while this Mac uses a personal hotspot or a network in Low Data Mode.",
  );
}

export function DownloadOptionsCard() {
  const bridge = useBridge();
  const options = useCommandState<DownloadOptionsPayload>(Commands.macGetDownloadOptions, {});
  const [saving, setSaving] = useState<DownloadOption>();
  const [failed, setFailed] = useState(false);

  async function update(option: DownloadOption, enabled: boolean) {
    setSaving(option);
    setFailed(false);
    try {
      options.replace(
        await bridge.send<DownloadOptionsPayload>(Commands.macSetDownloadOptions, {
          [option]: enabled,
        }),
      );
    } catch {
      setFailed(true);
    } finally {
      setSaving(undefined);
    }
  }

  return (
    <div className="astrid-settings-card astrid-settings-card--list">
      <div className="astrid-pref-list astrid-pref-list--plain">
        <ClientSwitchRow
          data-setting="sendsAlerts"
          label={t("Notify me when downloads finish")}
          detail={alertsDetail()}
          checked={options.data?.sendsAlerts ?? false}
          disabled={!!saving || !options.data}
          writing={saving === "sendsAlerts"}
          onChange={(enabled) => void update("sendsAlerts", enabled)}
        />
        <ClientSwitchRow
          data-setting="usesLimitedNetworks"
          label={t("Download on hotspots and in Low Data Mode")}
          detail={limitedNetworksDetail()}
          checked={options.data?.usesLimitedNetworks ?? false}
          disabled={!!saving || !options.data}
          writing={saving === "usesLimitedNetworks"}
          onChange={(enabled) => void update("usesLimitedNetworks", enabled)}
        />
      </div>
      {options.data?.alertsDenied ? (
        <span className="astrid-pref-row__error" role="alert">
          {t("Allow notifications for Astrid in System Settings, then turn this on again.")}
        </span>
      ) : null}
      {failed || options.error ? (
        <span className="astrid-pref-row__error" role="alert">
          {t("Couldn’t update download options.")}
        </span>
      ) : null}
    </div>
  );
}
