import type { CSSProperties } from "react";

export interface SkeletonProps {
  /** Width in CSS units. */
  width?: CSSProperties["width"];
  height?: CSSProperties["height"];
  radius?: number;
  className?: string;
}

/** A loading placeholder. Matches the native `LoadingSkeleton` rows' intent. */
export function Skeleton({ width = "100%", height = 16, radius = 8, className }: SkeletonProps) {
  return (
    <div
      className={["astrid-skeleton", className].filter(Boolean).join(" ")}
      style={{ width, height, borderRadius: radius }}
      aria-hidden="true"
    />
  );
}

export interface SkeletonRowProps {
  /** Number of skeleton lines. */
  lines?: number;
  spacing?: number;
}

/** A stack of text-like skeleton lines, for page placeholders. */
export function SkeletonText({ lines = 3, spacing = 10 }: SkeletonRowProps) {
  return (
    <div style={{ display: "flex", flexDirection: "column", gap: spacing }} aria-hidden="true">
      {Array.from({ length: lines }, (_, index) => (
        <Skeleton key={index} width={index === lines - 1 ? "70%" : "100%"} />
      ))}
    </div>
  );
}
