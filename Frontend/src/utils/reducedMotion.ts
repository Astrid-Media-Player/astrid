/** macOS Reduce Motion, for movement that CSS does not control. */
export const prefersReducedMotion = () =>
  window.matchMedia?.("(prefers-reduced-motion: reduce)").matches ?? false;
