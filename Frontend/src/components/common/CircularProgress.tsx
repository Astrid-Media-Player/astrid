/**
 * A compact circular progress ring for download states and activity.
 *
 * The ring is an SVG circle so its stroke can ease between updates, and an
 * indeterminate state rotates a short arc for queued/preparing work whose
 * percentage is not known yet.
 */
export function CircularProgress({
  value,
  indeterminate = false,
  size = 20,
  stroke = 2.2,
  label,
  className,
}: {
  /** Fraction complete, 0..1. Ignored when indeterminate. */
  value: number;
  indeterminate?: boolean;
  size?: number;
  stroke?: number;
  /** Accessible label; omitted when the parent already names the control. */
  label?: string;
  className?: string;
}) {
  const clamped = Number.isFinite(value) ? Math.min(1, Math.max(0, value)) : 0;
  const radius = Math.max(1, (size - stroke) / 2);
  const circumference = 2 * Math.PI * radius;
  const visible = indeterminate ? 0.28 : Math.max(0.001, clamped);
  const dashOffset = circumference * (1 - visible);
  return (
    <svg
      className={["astrid-circular-progress", className].filter(Boolean).join(" ")}
      width={size}
      height={size}
      viewBox={`0 0 ${size} ${size}`}
      data-indeterminate={indeterminate || undefined}
      role={label ? "progressbar" : undefined}
      aria-label={label}
      aria-valuemin={label && !indeterminate ? 0 : undefined}
      aria-valuemax={label && !indeterminate ? 100 : undefined}
      aria-valuenow={label && !indeterminate ? Math.round(clamped * 100) : undefined}
      aria-hidden={label ? undefined : true}
      focusable="false"
    >
      <circle
        className="astrid-circular-progress__track"
        cx={size / 2}
        cy={size / 2}
        r={radius}
        fill="none"
        strokeWidth={stroke}
      />
      <circle
        className="astrid-circular-progress__value"
        cx={size / 2}
        cy={size / 2}
        r={radius}
        fill="none"
        strokeWidth={stroke}
        strokeLinecap="round"
        strokeDasharray={circumference}
        strokeDashoffset={dashOffset}
        transform={`rotate(-90 ${size / 2} ${size / 2})`}
      />
    </svg>
  );
}
