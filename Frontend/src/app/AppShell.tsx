// The state-driven shell: renders the session stage the native side reports.
//
// Native macOS menu commands (Settings, Switch Profile, Sign Out) arrive over
// the bridge as `app.command` events. The shell owns where each command lands:
// Settings and Switch Profile are home-screen actions, while Sign Out applies
// on any signed-in stage and asks for confirmation first.
import { DialogPresence } from "../components/common/DialogPresence";
import { AuthShell } from "../features/connection/AuthShell";
import { ServerManager } from "../features/connection/ServerManager";
import { ServerManagerContext } from "./ServerManagerContext";
import { followSystemContrast } from "../appearance";
import { installSmoothScrolling } from "../utils/smoothScrolling";
import { memo, useCallback, useEffect, useState } from "react";
import { Commands, Events } from "../bridge/types";
import type { AppCommandName, AppCommandPayload, AppStateSnapshot } from "../bridge/types";
import { useBridge } from "./BridgeContext";
import { useServerUnavailable } from "../hooks/useServerUnavailable";
import { useBridgeEvent } from "../hooks/useBridgeEvent";
import { useLocale } from "../hooks/useLocale";
import { ConfirmDialog } from "../components/common/ConfirmDialog";
import { ConnectionScreen, ConnectionCheckBanner } from "../features/connection";
import { SignInScreen } from "../features/signin";
import { ProfilePickerScreen } from "../features/profiles";
import { HomeShell } from "../features/home";
import { PlaybackOverlay } from "../features/player";
import { SeasonalDecorations } from "./SeasonalDecorations";
import { t } from "../i18n";

export function AppShell({
  snapshot,
  session = 0,
}: {
  snapshot: AppStateSnapshot;
  session?: number;
}) {
  const bridge = useBridge();
  const unavailable = useServerUnavailable(!!snapshot.interruption, session);
  const [managing, setManaging] = useState(false);
  const manageServers = useCallback(() => setManaging(true), []);
  useEffect(() => {
    if (snapshot.smoothScrolling) return installSmoothScrolling();
  }, [snapshot.smoothScrolling]);
  useEffect(followSystemContrast, []);
  useEffect(() => {
    document.documentElement.dataset.transparency = snapshot.reducesTransparency
      ? "reduced"
      : "normal";
  }, [snapshot.reducesTransparency]);
  // The home screen is keyed by profile below, so a menu command aimed at it is
  // forwarded through a nonce the current HomeShell watches. Native never
  // reaches into the React tree directly.
  const [homeCommand, setHomeCommand] = useState<HomeCommand>(undefined);
  useEffect(() => setHomeCommand(undefined), [snapshot.profile?.id]);
  const [confirmingSignOut, setConfirmingSignOut] = useState(false);

  useEffect(() => {
    setManaging(false);
    setConfirmingSignOut(false);
  }, [session]);

  useBridgeEvent<AppCommandPayload>(Events.command, (payload) => {
    switch (payload?.command) {
      case "search":
      case "favorites":
      case "settings":
      case "downloads":
      case "back":
      case "switchProfile": {
        const worksOffline = ["settings", "downloads", "back"].includes(payload.command);
        if (snapshot.stage === "home" && (!unavailable || worksOffline)) {
          setHomeCommand({ command: payload.command, nonce: Date.now() });
        }
        break;
      }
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
    <ServerManagerContext.Provider value={manageServers}>
      <div className="astrid-shell" {...(managing ? { inert: "" } : {})}>
        <SeasonalDecorations
          decoration={
            snapshot.seasonalEffects?.canDraw ? snapshot.seasonalEffects.decoration : undefined
          }
          enabled={snapshot.seasonalEffects?.enabled}
        />
        <Stage
          snapshot={snapshot}
          homeCommand={homeCommand}
          unavailable={unavailable}
          session={session}
          covered={managing}
        />
        <ConnectionCheckBanner
          command={Commands.connectionRetry}
          interrupted={unavailable}
          description={t("Server actions are unavailable. Check Downloads for offline playback.")}
        />
        <PlaybackOverlay key={session} />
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
      <DialogPresence>
        {managing ? (
          <ServerManager unavailable={unavailable} onClose={() => setManaging(false)} />
        ) : null}
      </DialogPresence>
    </ServerManagerContext.Provider>
  );
}

export type HomeCommand =
  { command: Exclude<AppCommandName, "signOut">; nonce: number } | undefined;

function Stage({
  snapshot,
  homeCommand,
  unavailable,
  session,
  covered,
}: {
  session: number;
  covered: boolean;
  unavailable: boolean;
  snapshot: AppStateSnapshot;
  homeCommand: HomeCommand;
}) {
  switch (snapshot.stage) {
    case "connection":
    case "signIn":
      return (
        <AuthShell seasonalEffects={snapshot.seasonalEffects}>
          <AuthForm
            key={session}
            stage={snapshot.stage}
            serverAddress={snapshot.server?.baseURL}
            covered={covered}
          />
        </AuthShell>
      );
    case "profilePicker":
      return (
        <ProfilePickerScreen
          interrupted={unavailable}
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
            session,
            snapshot.server?.baseURL,
            snapshot.server?.serverID ?? snapshot.server?.baseURL,
            snapshot.account?.id ?? snapshot.account?.username,
            snapshot.profile?.id,
          ])}
          snapshot={snapshot}
          serverUnavailable={unavailable}
          menuCommand={homeCommand}
        />
      );
  }
}

// A decoration update leaves the active form and its focus where they are.
const AuthForm = memo(function AuthForm({
  stage,
  serverAddress,
  covered,
}: {
  stage: "connection" | "signIn";
  serverAddress?: string;
  covered: boolean;
}) {
  useLocale();
  return stage === "connection" ? (
    <ConnectionScreen covered={covered} />
  ) : (
    <SignInScreen
      server={serverAddress ? { baseURL: serverAddress } : undefined}
      covered={covered}
    />
  );
});
