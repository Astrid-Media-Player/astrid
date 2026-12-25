import { useEffect, useState } from "react";
import { localDay, untilTomorrow } from "./calendar";

function clock(now = new Date()) {
  return { day: localDay(now), zone: Intl.DateTimeFormat().resolvedOptions().timeZone };
}

export function useLocalDay() {
  const [today, setToday] = useState(clock);
  useEffect(() => {
    let timer: number;
    function check() {
      window.clearTimeout(timer);
      const now = new Date();
      const next = clock(now);
      setToday((old) => (old.day === next.day && old.zone === next.zone ? old : next));
      // Wake just after the next local midnight. The short margin keeps a
      // timer that fires a fraction early from spinning before the day turns.
      timer = window.setTimeout(check, untilTomorrow(now) + 50);
    }
    function checkWhenVisible() {
      if (!document.hidden) check();
    }
    check();
    window.addEventListener("focus", check);
    document.addEventListener("visibilitychange", checkWhenVisible);
    return () => {
      window.clearTimeout(timer);
      window.removeEventListener("focus", check);
      document.removeEventListener("visibilitychange", checkWhenVisible);
    };
  }, []);
  return today;
}
