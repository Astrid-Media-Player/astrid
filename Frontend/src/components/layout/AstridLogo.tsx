import logo from "../../assets/astrid-logo-white.svg";
import mark from "../../assets/astrid-mark.svg";

export function AstridLogo({
  variant = "full",
  className,
}: {
  variant?: "full" | "mark";
  className?: string;
}) {
  const classes = `astrid-logo astrid-logo--${variant} ${className ?? ""}`.trim();
  const src = variant === "mark" ? mark : logo;
  return <img className={classes} src={src} alt="Astrid" draggable={false} />;
}
