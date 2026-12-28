// Mirror LoadingSpinner.swift so both renderers draw the same open arc.
const metrics = {
  inline: [14, 1.75],
  section: [20, 2],
  page: [28, 2.5],
} as const;

export function Spinner({
  size = "inline",
  label,
  className,
}: {
  size?: keyof typeof metrics;
  /** Omit when the enclosing control or status already describes the wait. */
  label?: string;
  className?: string;
}) {
  const [diameter, stroke] = metrics[size];
  return (
    <svg
      className={["astrid-spin", className].filter(Boolean).join(" ")}
      width={diameter}
      height={diameter}
      viewBox={`0 0 ${diameter} ${diameter}`}
      role={label ? "progressbar" : undefined}
      aria-label={label}
      aria-hidden={label ? undefined : true}
      focusable="false"
      data-indeterminate
    >
      <circle
        cx={diameter / 2}
        cy={diameter / 2}
        r={(diameter - stroke - 2) / 2}
        fill="none"
        stroke="currentColor"
        strokeWidth={stroke}
        strokeLinecap="round"
        pathLength={100}
        strokeDasharray="72 100"
        transform={`rotate(-40 ${diameter / 2} ${diameter / 2})`}
      />
    </svg>
  );
}
