import { useEffect, useState, type ReactNode } from "react";
import { Icon } from "../components/common/Icon";

/** Quick handoffs stay on the window background. Longer waits still offer a way out. */
export function SessionTransition({ label, children }: { label: string; children?: ReactNode }) {
  const [pending, setPending] = useState(false);
  const [slow, setSlow] = useState(false);
  useEffect(() => {
    const spinner = window.setTimeout(() => setPending(true), 250);
    const actions = window.setTimeout(() => setSlow(true), 1200);
    return () => {
      window.clearTimeout(spinner);
      window.clearTimeout(actions);
    };
  }, []);
  return (
    <div className="astrid-boot">
      {pending ? (
        <div role="status">
          <Icon name="spinner" size={20} className="astrid-spin" />
          <span className="astrid-visually-hidden">{label}</span>
        </div>
      ) : null}
      {slow ? children : null}
    </div>
  );
}
