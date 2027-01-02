import type { ReactNode } from "react";
import { AstridLogo } from "../../components/layout/AstridLogo";

/** Keeps the branding and scroll viewport in place while native changes stage. */
export function AuthShell({ children }: { children: ReactNode }) {
  return (
    <main className="astrid-screen astrid-auth">
      <div className="astrid-screen__inner">
        <header className="astrid-auth__brand">
          <AstridLogo />
        </header>
        {children}
      </div>
    </main>
  );
}
