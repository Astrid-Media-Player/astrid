/**
 * Holds a title's writes back until native can take them.
 *
 * `TitleDetailModel+ActionGate.swift` drops a write that overlaps another
 * without saying so. Only the watched writes of different episodes may run
 * together. Everything else has the title to itself.
 */
export function createTitleActionQueue() {
  const titles = new Map<string, { last: Promise<unknown>; episodes: Set<Promise<unknown>> }>();

  return function enqueue<T>(
    itemID: string,
    kind: "title" | "episodeWatched",
    write: () => Promise<T>,
  ): Promise<T> {
    const title = titles.get(itemID) ?? { last: Promise.resolve(), episodes: new Set() };
    titles.set(itemID, title);
    const earlier =
      kind === "title" ? Promise.allSettled([title.last, ...title.episodes]) : title.last;
    const running = earlier.then(write);
    // A failed write must not hold up the ones behind it.
    const settled = running.then(
      () => undefined,
      () => undefined,
    );
    if (kind === "title") title.last = settled;
    else {
      title.episodes.add(settled);
      void settled.then(() => title.episodes.delete(settled));
    }
    return running;
  };
}
