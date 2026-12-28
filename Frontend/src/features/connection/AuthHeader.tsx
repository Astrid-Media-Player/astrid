import type { ReactNode } from "react";
import { AstridLogo } from "../../components/layout/AstridLogo";
import { t } from "../../i18n";

/** The logo and tagline that lead the connect and sign-in screens. */
export function AuthHeader({ children }: { children?: ReactNode }) {
  return (
    <header>
      <h1 className="astrid-auth__brand">
        <AstridLogo />
      </h1>
      <p className="astrid-screen__subtitle">{t("Watch your Silo server on your Mac")}</p>
      {children}
    </header>
  );
}
