import type { ReactNode } from "react";
import type { SeasonalEffectsState } from "../../bridge/types";
import { AstridLogo } from "../../components/layout/AstridLogo";
import { SeasonalEffectsControl } from "./SeasonalEffectsControl";

/** Keeps the branding and scroll viewport in place while native changes stage. */
export function AuthShell({
  children,
  seasonalEffects,
}: {
  children: ReactNode;
  seasonalEffects?: SeasonalEffectsState;
}) {
  return (
    <main className="astrid-screen astrid-auth">
      <div className="astrid-screen__inner">
        <header className="astrid-auth__brand">
          <AstridLogo />
        </header>
        {children}
      </div>
      {seasonalEffects ? <SeasonalEffectsControl {...seasonalEffects} /> : null}
    </main>
  );
}
