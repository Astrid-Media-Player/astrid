// Preserve the collapsed crop while reading a long overview. The episode
// panel sits flush below the season strip, so its entire height is transient.
export function measureBackdropHeight(header: HTMLElement): number | undefined {
  if (header.querySelector('.astrid-detail__overview-toggle[aria-expanded="true"]'))
    return undefined;
  const episodes = header.querySelector(".astrid-episodes-panel");
  return header.getBoundingClientRect().height - (episodes?.getBoundingClientRect().height ?? 0);
}
