// The state-driven shell: renders the session stage the native side reports.
//
// Native macOS menu commands (Settings, Switch Profile, Sign Out) arrive over
// the bridge as `app.command` events. The shell owns where each command lands:
// Settings and Switch Profile are home-screen actions, while Sign Out applies
// on any signed-in stage and asks for confirmation first.
import { ServerManager } from "../features/connection/ServerManager";
import { ServerManagerContext } from "./ServerManagerContext";
import { installSmoothScrolling } from "../utils/smoothScrolling";
import { useEffect, useState } from "react";
import { Commands, Events } from "../bridge/types";
import type { AppCommandName, AppCommandPayload, AppStateSnapshot } from "../bridge/types";
import { useBridge } from "./BridgeContext";
import { useBridgeEvent } from "../hooks/useBridgeEvent";
import { ConfirmDialog } from "../components/common/ConfirmDialog";
import { ConnectionScreen, ConnectionInterruptionScreen } from "../features/connection";
import { SignInScreen } from "../features/signin";
import { ProfilePickerScreen } from "../features/profiles";
import { HomeShell } from "../features/home";
import { PlaybackOverlay } from "../features/player";
import { t } from "../i18n";

export function AppShell({ snapshot }: { snapshot: AppStateSnapshot }) {
  const bridge = useBridge();
  const [managing, setManaging] = useState(false);
  useEffect(() => {
    if (snapshot.smoothScrolling) return installSmoothScrolling();
  }, [snapshot.smoothScrolling]);
  // The home screen is keyed by profile below, so a menu command aimed at it is
  // forwarded through a nonce the current HomeShell watches. Native never
  // reaches into the React tree directly.
  const [homeCommand, setHomeCommand] = useState<HomeCommand>(undefined);
  useEffect(() => setHomeCommand(undefined), [snapshot.profile?.id]);
  const [confirmingSignOut, setConfirmingSignOut] = useState(false);

  useBridgeEvent<AppCommandPayload>(Events.command, (payload) => {
    switch (payload?.command) {
      case "search":
      case "favorites":
      case "settings":
      case "switchProfile":
        if (snapshot.stage === "home") {
          setHomeCommand({ command: payload.command, nonce: Date.now() });
        }
        break;
      case "signOut":
        setConfirmingSignOut(true);
        break;
      default:
        break;
    }
  });

  // Signing out is only meaningful once a session exists (sign-in screen,
  // profile picker or home); the connection screen has nothing to sign out of.
  const signedIn = snapshot.stage !== "connection";

  return (
    <ServerManagerContext.Provider value={() => setManaging(true)}>
      <div className="astrid-shell">
        <Stage snapshot={snapshot} homeCommand={homeCommand} />
        <PlaybackOverlay />
        {/* The connection-interruption screen sits over the whole interface as
          an overlay: the stage above (route, history, scroll positions, open
          overlays) is never unmounted or replaced, so reconnection returns to
          exactly the same place. */}
        <ConnectionInterruptionScreen
          key={snapshot.interruption ? "interrupted" : "connected"}
          launching={snapshot.stage === "signIn" || snapshot.stage === "profilePicker"}
          initialInterruption={snapshot.interruption}
        />
        {confirmingSignOut && signedIn ? (
          <ConfirmDialog
            title={t("Sign out?")}
            message={t("Are you sure you want to sign out of Astrid?")}
            icon="signOut"
            destructive
            confirmLabel={t("Sign out")}
            onCancel={() => setConfirmingSignOut(false)}
            onConfirm={() => {
              setConfirmingSignOut(false);
              void bridge.send(Commands.signOut, {}).catch(() => {});
            }}
          />
        ) : null}
      </div>
      {managing ? <ServerManager onClose={() => setManaging(false)} /> : null}
    </ServerManagerContext.Provider>
  );
}

export type HomeCommand =
  { command: Exclude<AppCommandName, "signOut">; nonce: number } | undefined;

function Stage({
  snapshot,
  homeCommand,
}: {
  snapshot: AppStateSnapshot;
  homeCommand: HomeCommand;
}) {
  switch (snapshot.stage) {
    case "connection":
      return <ConnectionScreen />;
    case "signIn":
      return <SignInScreen server={snapshot.server} />;
    case "profilePicker":
      return (
        <ProfilePickerScreen
          interrupted={!!snapshot.interruption}
          scopeServer={snapshot.server?.serverID ?? snapshot.server?.baseURL}
          scopeAccount={snapshot.account?.id ?? snapshot.account?.username}
        />
      );
    case "home":
      // A home screen belongs to one profile: keying it by the profile makes a
      // switch remount the shell with fresh page state, so the new profile's
      // Home is requested instead of reusing the previous profile's state.
      return (
        <HomeShell
          key={JSON.stringify([
            snapshot.server?.serverID ?? snapshot.server?.baseURL,
            snapshot.account?.id ?? snapshot.account?.username,
            snapshot.profile?.id,
          ])}
          snapshot={snapshot}
          menuCommand={homeCommand}
        />
      );
  }
}
