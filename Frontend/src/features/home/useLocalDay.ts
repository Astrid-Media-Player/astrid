import { useEffect, useState } from "react";
import { localDay, untilTomorrow } from "./calendar";

function clock() {
  return { day: localDay(new Date()), zone: Intl.DateTimeFormat().resolvedOptions().timeZone };
}

export function useLocalDay() {
  const [today, setToday] = useState(clock);
  useEffect(() => {
    let timer: number;
    function check() {
      window.clearTimeout(timer);
      const next = clock();
      setToday((old) => (old.day === next.day && old.zone === next.zone ? old : next));
      // Recheck after sleep or a system clock adjustment as well as at midnight.
      timer = window.setTimeout(check, Math.min(60_000, untilTomorrow(new Date())));
    }
    check();
    window.addEventListener("focus", check);
    document.addEventListener("visibilitychange", check);
    return () => {
      window.clearTimeout(timer);
      window.removeEventListener("focus", check);
      document.removeEventListener("visibilitychange", check);
    };
  }, []);
  return today;
}
