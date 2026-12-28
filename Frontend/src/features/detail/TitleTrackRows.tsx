import { useBridge } from "../../app/BridgeContext";
import { Commands, Events } from "../../bridge/types";
import type { TitleTrackChoice, TitleTrackOption, TitleTracks } from "../../bridge/types";
import { Skeleton } from "../../components/common/Skeleton";
import { Tooltip } from "../../components/common/Tooltip";
import { trackLabel } from "./trackLabel";
import { Select } from "../../components/forms/Input";
import {
  SEARCHABLE_SELECT_THRESHOLD,
  SearchableSelect,
} from "../../components/forms/SearchableSelect";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useCommandState } from "../../hooks/useCommandState";
import { t } from "../../i18n";

export function TitleTrackRows({
  itemID,
  choice,
  onChange,
}: {
  itemID: string;
  choice?: TitleTrackChoice;
  onChange: (value: TitleTrackChoice) => void;
}) {
  const bridge = useBridge();
  const picked = choice?.pinsFile ? choice.fileID : undefined;
  const { data, replace, settled } = useCommandState<TitleTracks | null>(
    Commands.titleTracks,
    picked ? { itemID, fileID: picked } : { itemID },
    JSON.stringify([itemID, picked]),
  );
  const selected = choice?.fileID === data?.fileID ? choice : undefined;
  useBridgeEvent<{ fileID: string; track: TitleTrackOption }>(
    Events.titleSubtitleAdded,
    ({ fileID, track }) => {
      if (!data || data.fileID !== fileID) return;
      replace({
        ...data,
        subtitles: [...data.subtitles.filter((row) => row.id !== track.id), track],
      });
      onChange({ ...selected, fileID, subtitle: track.id });
    },
  );
  if (!settled && !data) return <TitleTrackSkeleton />;
  if (!data) return null;
  const { fileID, video, audio, audioIndex, subtitles, versions } = data;
  const none = t("None");
  return (
    <dl className="astrid-detail__tracks">
      <dt>{t("Video")}</dt>
      <dd>
        {versions.length > 1 ? (
          <TrackPicker
            label={t("Version")}
            value={fileID}
            options={versions}
            // The tracks belong to a file, so choices for another do not carry over.
            onSelect={(fileID) => onChange({ fileID, pinsFile: true })}
          />
        ) : (
          video || "—"
        )}
      </dd>
      <dt>{t("Audio")}</dt>
      <dd>
        {audio.length < 2 ? (
          audio[0] || none
        ) : (
          <TrackPicker
            label={t("Audio")}
            value={selected?.audio ?? String(audio[audioIndex] ? audioIndex : 0)}
            options={audio.map((label, index) => ({ id: String(index), label }))}
            onSelect={(audio) => onChange({ ...selected, fileID, audio })}
          />
        )}
      </dd>
      <dt>{t("Subtitles")}</dt>
      <dd>
        <TrackPicker
          label={t("Subtitles")}
          value={selected?.subtitle ?? "auto"}
          options={[
            { id: "auto", label: t("Automatic") },
            { id: "off", label: none },
            ...subtitles,
            { id: "browse", label: t("Browse Subtitles…") },
          ]}
          onSelect={(subtitle) => {
            if (subtitle === "browse") {
              void bridge
                .send(Commands.titleTracks, { itemID, browseFileID: fileID })
                .catch(() => {});
            } else {
              const next: TitleTrackChoice = { ...selected, fileID, subtitle };
              if (subtitle === "auto") delete next.subtitle;
              onChange(next);
            }
          }}
        />
      </dd>
    </dl>
  );
}

function TrackPicker({
  label,
  value,
  options,
  onSelect,
}: {
  label: string;
  value: string;
  options: TitleTrackOption[];
  onSelect: (id: string) => void;
}) {
  const fullLabel = options.find((option) => option.id === value)?.label;
  const searchable = options.length > SEARCHABLE_SELECT_THRESHOLD;
  const control = searchable ? (
    <SearchableSelect
      aria-label={label}
      value={value}
      options={options.map((option) => ({
        value: option.id,
        label: trackLabel(option.label),
        keywords: [option.label],
      }))}
      searchLabel={label}
      onChange={onSelect}
    />
  ) : (
    <Select aria-label={label} value={value} onChange={(event) => onSelect(event.target.value)}>
      {options.map((option) => (
        <option key={option.id} value={option.id} aria-label={option.label}>
          {trackLabel(option.label)}
        </option>
      ))}
    </Select>
  );
  return (
    <Tooltip label={fullLabel && fullLabel.length > 26 ? fullLabel : undefined}>{control}</Tooltip>
  );
}

export function TitleTrackSkeleton() {
  return (
    <div className="astrid-detail__tracks astrid-detail-skeleton__tracks" aria-hidden="true">
      <Skeleton width={40} height={12} radius={4} />
      <Skeleton width={108} height={12} radius={4} />
      <Skeleton width={42} height={12} radius={4} />
      <Skeleton width={152} height={26} radius={6} />
      <Skeleton width={62} height={12} radius={4} />
      <Skeleton width={116} height={26} radius={6} />
    </div>
  );
}
