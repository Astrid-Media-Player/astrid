import type { HTMLAttributes, ReactNode } from "react";
import { artworkSource } from "../../utils/artworkSource";

export interface CardProps extends HTMLAttributes<HTMLDivElement> {
  children?: ReactNode;
  /** Sets the surface as interactive (adds hover affordance for whole-card targets). */
  interactive?: boolean;
}

/** A raised surface. Content decides its own layout; the card only surfaces. */
export function Card({ interactive = false, className, children, ...rest }: CardProps) {
  const classes = ["astrid-card", interactive ? "astrid-card--interactive" : "", className]
    .filter(Boolean)
    .join(" ");
  return (
    <div className={classes} {...rest}>
      {children}
    </div>
  );
}

export interface CardMediaProps {
  src: string;
  alt?: string;
  /** Aspect ratio in the form "2/3" (poster) or "16/9" (backdrop). */
  ratio?: string;
}

/** A card's artwork, sized to a poster/backdrop ratio. */
export function CardMedia({ src, alt = "", ratio = "2/3" }: CardMediaProps) {
  return (
    <div className="astrid-card-media" style={{ aspectRatio: ratio }}>
      <img src={artworkSource(src)} alt={alt} loading="lazy" draggable={false} />
    </div>
  );
}
