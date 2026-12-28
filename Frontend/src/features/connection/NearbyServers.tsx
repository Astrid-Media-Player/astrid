import { useEffect, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type { DiscoveredServersPayload } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";

// The server manager can open over the connection screen. Native keeps looking
// until the last list has gone.
let lists = 0;

/** The Silo servers advertised on this network. Picking one only fills in its
 * address, because anything on the network can advertise a server. */
export function NearbyServers({
  disabled,
  onPick,
}: {
  disabled: boolean;
  onPick: (address: string) => void;
}) {
  const bridge = useBridge();
  const [found, setFound] = useState<DiscoveredServersPayload>();
  useBridgeEvent<DiscoveredServersPayload>(Events.macServersFound, setFound);

  useEffect(() => {
    let live = true;
    lists++;
    bridge
      .send<DiscoveredServersPayload>(Commands.macDiscoverServers, { active: true })
      .then((next) => {
        if (live) setFound(next);
      })
      .catch(() => {});
    return () => {
      live = false;
      if (--lists === 0) {
        void bridge.send(Commands.macDiscoverServers, { active: false }).catch(() => {});
      }
    };
  }, [bridge]);

  if (found?.isDenied) {
    return (
      <div className="astrid-note">
        <Icon name="info" size={14} />
        <span>
          {t(
            "To find servers on your network, allow Astrid in System Settings › Privacy & Security › Local Network.",
          )}
        </span>
      </div>
    );
  }
  if (!found?.servers?.length) return null;
  return (
    <div className="astrid-form" role="group" aria-label={t("On your network")}>
      <span className="astrid-screen__subtitle">{t("On your network")}</span>
      {found.servers.map((server) => (
        <button
          key={server.id}
          type="button"
          className="astrid-provider"
          disabled={disabled}
          onClick={() => onPick(server.address)}
        >
          <span>{server.name}</span>
          <span className="astrid-screen__subtitle">{server.address}</span>
        </button>
      ))}
    </div>
  );
}
