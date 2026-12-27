import "./wrapped.css";

/** The present that opens Silo Wrapped. The lid is its own group so it can
 * lift on hover and fly off when the present is opened. */
export function Gift({ className }: { className?: string }) {
  return (
    <svg
      className={["wrapped-gift", className].filter(Boolean).join(" ")}
      viewBox="0 0 100 100"
      aria-hidden="true"
    >
      <g className="wrapped-gift__box">
        <path d="M14 46h72v40a8 8 0 0 1-8 8H22a8 8 0 0 1-8-8z" fill="#ff3d8b" />
        <path d="M14 46h72v9H14z" fill="#1b0638" opacity=".22" />
        <path d="M41 46h18v48H41z" fill="#ffd60a" />
      </g>
      <g className="wrapped-gift__lid">
        <path
          d="M50 28C38 4 14 8 18 21c2 8 18 9 32 7zM50 28C62 4 86 8 82 21c-2 8-18 9-32 7z"
          fill="none"
          stroke="#ffd60a"
          strokeWidth="8"
          strokeLinejoin="round"
        />
        <rect x="8" y="28" width="84" height="20" rx="6" fill="#ff6fab" />
        <path d="M41 28h18v20H41z" fill="#ffe55c" />
        <circle cx="50" cy="27" r="7" fill="#ffb800" />
      </g>
    </svg>
  );
}
