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

  return (
    <Tooltip label={label} placement="bottom">
      <button
        type="button"
        role="switch"
        aria-checked={enabled}
        aria-label={label}
        className="astrid-seasonal-control"
        onClick={() => {
          const payload: SetSeasonalDecorationsPayload = { value: !enabled };
          void bridge.send<void>(Commands.setSeasonalDecorations, payload).catch(() => {
            showToast({ tone: "error", message: t("Couldn’t save seasonal decorations.") });
          });
        }}
      >
        <span className="astrid-seasonal-control__stops" aria-hidden="true" />
        <span className="astrid-seasonal-control__thumb">
          <Icon name={seasonalIcons[decoration]} size={16} />
        </span>
      </button>
    </Tooltip>
  );
}
