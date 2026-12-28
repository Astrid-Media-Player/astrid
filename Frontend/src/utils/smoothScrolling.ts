// Keep the remaining travel on repeated wheel ticks, but discard it as soon
// as the user reverses direction. Never accumulate travel past an edge.
export function scrollTarget(position: number, target: number, delta: number, max: number) {
  const start = (target - position) * delta > 0 ? target : position;
  return Math.max(0, Math.min(max, start + delta));
}

export function installSmoothScrolling() {
  const reduced = window.matchMedia("(prefers-reduced-motion: reduce)");
  let active: Element | null = null;
  let target = 0;
  let position = 0;
  let lastTime = 0;
  let frame = 0;

  function stop() {
    cancelAnimationFrame(frame);
    active = null;
  }

  function animate(time: number) {
    // Yield to navigation, scroll restoration and scrollbar dragging.
    if (!active?.isConnected || active.scrollTop !== position || reduced.matches) return stop();
    const remaining = target - position;
    const elapsed = Math.max(4, time - lastTime);
    lastTime = time;
    const step = remaining * (1 - Math.exp(-elapsed / 45));
    active.scrollTop =
      Math.abs(remaining) <= 1 ? target : position + Math.sign(step) * Math.max(1, Math.abs(step));
    if (active.scrollTop === position || Math.abs(target - active.scrollTop) < 0.5) return stop();
    position = active.scrollTop;
    frame = requestAnimationFrame(animate);
  }

  function wheel(event: WheelEvent) {
    if (
      reduced.matches ||
      event.defaultPrevented ||
      !event.cancelable ||
      event.ctrlKey ||
      event.metaKey ||
      event.shiftKey ||
      event.deltaX ||
      !event.deltaY ||
      !(event.target instanceof Element) ||
      event.target.closest("input, textarea, select, [contenteditable]")
    )
      return stop();

    for (let node: Element | null = event.target; node; node = node.parentElement) {
      const max = node.scrollHeight - node.clientHeight;
      if (max <= 0) continue;
      const style = getComputedStyle(node);
      if (style.overflowY !== "auto" && style.overflowY !== "scroll") continue;
      const unit =
        event.deltaMode === WheelEvent.DOM_DELTA_PAGE
          ? node.clientHeight
          : event.deltaMode === WheelEvent.DOM_DELTA_LINE
            ? parseFloat(style.lineHeight) || 16
            : 1;
      const current = node.scrollTop;
      const continuing = active === node && current === position;
      const next = scrollTarget(current, continuing ? target : current, event.deltaY * unit, max);
      if (next === current) {
        if (style.overscrollBehaviorY === "auto") continue;
        return stop();
      }
      event.preventDefault();
      target = next;
      if (!continuing) {
        stop();
        active = node;
        position = current;
        lastTime = performance.now();
        frame = requestAnimationFrame(animate);
      }
      return;
    }
    stop();
  }

  document.addEventListener("wheel", wheel, { passive: false });
  document.addEventListener("pointerdown", stop, true);
  document.addEventListener("keydown", stop, true);
  return () => {
    stop();
    document.removeEventListener("wheel", wheel);
    document.removeEventListener("pointerdown", stop, true);
    document.removeEventListener("keydown", stop, true);
  };
}
