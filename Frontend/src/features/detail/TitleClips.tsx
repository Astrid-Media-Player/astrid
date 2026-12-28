import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type { TitleClip } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { t } from "../../i18n";

/** A title's extras, which play in Astrid, and its trailers, which open on the
 * site that hosts them. */
export function TitleClips({
  extras = [],
  trailers = [],
}: {
  extras?: TitleClip[];
  trailers?: TitleClip[];
}) {
  const bridge = useBridge();
  const clips = [...extras, ...trailers];
  if (clips.length === 0) return null;
  const open = (clip: TitleClip) =>
    void (
      clip.itemID
        ? bridge.send(Commands.playbackStartItem, { itemID: clip.itemID })
        : bridge.send(Commands.openExternal, { url: clip.url })
    ).catch(() => {});
  return (
    <section>
      <h3 className="astrid-detail__section-title">
        {extras.length > 0 ? t("Extras & Trailers") : t("Trailers")}
      </h3>
      <div className="astrid-detail__clips">
        {clips.map((clip) => (
          <Button
            key={clip.itemID ?? clip.url}
            type="button"
            icon={clip.itemID ? "play" : "externalLink"}
            onClick={() => open(clip)}
          >
            {clip.title || t("Trailer")}
          </Button>
        ))}
      </div>
    </section>
  );
}
