import { useLayoutEffect, useRef, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type {
  SeasonalDecoration,
  SeasonalEffectsState,
  SetSeasonalDecorationsPayload,
} from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import type { IconName } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import { showToast } from "../../components/common/toasts";
import { t } from "../../i18n";

const seasonalIcons: Record<SeasonalDecoration, IconName> = {
  christmas: "snowflake",
  newYear: "confetti",
  halloween: "ghost",
};

export function SeasonalEffectsControl({
  decoration,
  enabled,
}: Pick<SeasonalEffectsState, "decoration" | "enabled">) {
  const bridge = useBridge();
  const label = t("Seasonal decorations");
  const latestChoice = useRef<SetSeasonalDecorationsPayload>();
  const writes = useRef(Promise.resolve());
  const [saved, setSaved] = useState<SetSeasonalDecorationsPayload>();

  useLayoutEffect(() => {
    if (saved === latestChoice.current && saved?.value === enabled) {
      latestChoice.current = undefined;
    }
  }, [enabled, saved]);

  const toggle = () => {
    // Take clicks against the latest intent while native snapshots catch up.
    const choice = { value: !(latestChoice.current?.value ?? enabled) };
    latestChoice.current = choice;
    writes.current = writes.current.then(async () => {
      try {
        await bridge.send<void>(Commands.setSeasonalDecorations, choice);
        setSaved(choice);
      } catch {
        if (latestChoice.current === choice) {
          latestChoice.current = undefined;
          showToast({ tone: "error", message: t("Couldn’t save seasonal decorations.") });
        }
      }
    });
  };

  return (
    <Tooltip label={label} placement="bottom">
      <button
        type="button"
        role="switch"
        aria-checked={enabled}
        aria-label={label}
        className="astrid-seasonal-control"
        onClick={toggle}
      >
        <span className="astrid-seasonal-control__stops" aria-hidden="true" />
        <span className="astrid-seasonal-control__thumb">
          <Icon name={seasonalIcons[decoration]} size={16} />
        </span>
      </button>
    </Tooltip>
  );
}
