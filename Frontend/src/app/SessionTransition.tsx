import { Spinner } from "../components/common/Spinner";
import { useEffect, useState, type ReactNode } from "react";

/** Quick handoffs stay on the window background. Longer waits still offer a way out. */
export function SessionTransition({ label, children }: { label: string; children?: ReactNode }) {
  const [slow, setSlow] = useState(false);
  useEffect(() => {
    const actions = window.setTimeout(() => setSlow(true), 1200);
    return () => window.clearTimeout(actions);
  }, []);
  return (
    <div className="astrid-boot">
      <Spinner size="page" label={label} />
      {slow ? children : null}
    </div>
  );
}
