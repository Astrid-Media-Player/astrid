import { type ReactNode, useEffect, useState } from "react";
import type { LiveTVChannel } from "../../bridge/types";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useStoredChoice } from "../../hooks/useStoredChoice";
import { t } from "../../i18n";

/** A logo the server is still fetching answers later, so it is asked for again. */
const RETRY_MS = [3_000, 6_000, 12_000];

/** "Movies Marathon" is MM and "Planet" is PL: a mark for a channel without a logo. */
export function channelInitials(name: string): string {
  const words = name.split(/[\s\-_/]+/).filter((word) => /^[\p{L}\p{N}]/u.test(word));
  const letters =
    words.length > 1 ? words.slice(0, 2).map((word) => [...word][0]) : [...name.trim()];
  return letters.slice(0, 2).join("").toLocaleUpperCase();
}

/** A channel's logo on a plate that suits its art, or its initials when it has none. */
export function ChannelLogo({
  channel,
  size = "md",
  fallback,
  onFailed,
}: {
  channel: LiveTVChannel;
  /** `label` is as wide as the art, to stand where the channel's name would. */
  size?: "xs" | "sm" | "md" | "lg" | "label";
  /** Shown until the logo is there, instead of the channel's initials. */
  fallback?: ReactNode;
  /** Whether the logo could not be shown, each time that is found out. */
  onFailed?: (failed: boolean) => void;
}) {
  const [attempt, setAttempt] = useState(0);
  const [failed, setFailed] = useState(false);
  const [loaded, setLoaded] = useState(false);
  // biome-ignore lint/correctness/useExhaustiveDependencies: a new address starts over
  useEffect(() => {
    setAttempt(0);
    setFailed(false);
    setLoaded(false);
  }, [channel.logoURL]);
  const wait = RETRY_MS[attempt];
  useEffect(() => {
    if (!failed || wait === undefined) return;
    const timer = window.setTimeout(() => {
      setAttempt((value) => value + 1);
      setFailed(false);
    }, wait);
    return () => window.clearTimeout(timer);
  }, [failed, wait]);

  return (
    <span
      className="astrid-channel-logo"
      data-size={size}
      data-color={channel.color}
      data-tone={loaded ? channel.logoTone : undefined}
      data-loaded={loaded || undefined}
      aria-hidden="true"
    >
      {channel.logoURL && !failed ? (
        <ArtworkImage
          src={channel.logoURL}
          imageKey={attempt}
          alt=""
          loading="lazy"
          draggable={false}
          kind="logo"
          mediaID={channel.id}
          onLoad={() => {
            setLoaded(true);
            onFailed?.(false);
          }}
          onError={() => {
            setFailed(true);
            onFailed?.(true);
          }}
        />
      ) : null}
      {loaded && !failed
        ? null
        : (fallback ?? (
            <span className="astrid-channel-logo__monogram">{channelInitials(channel.name)}</span>
          ))}
    </span>
  );
}

/** A channel's name, then the number a viewer knows it by. */
export function ChannelName({ channel }: { channel: LiveTVChannel }) {
  return (
    <span className="astrid-channel-name">
      <span className="astrid-channel-name__name">{channel.name}</span>
      {channel.number ? (
        <span className="astrid-channel-name__number">
          {t("Ch {number}", { number: channel.number })}
        </span>
      ) : null}
    </span>
  );
}

/** Whether pictures carry a channel's logo in place of its name, on this Mac. */
export function useLogoLabels() {
  const [label, setLabel] = useStoredChoice("astrid.liveTV.channelLabel", ["name", "logo"]);
  return [label === "logo", (logos: boolean) => setLabel(logos ? "logo" : "name")] as const;
}

/** The channel in the corner of a picture, as a broadcaster would mark it. */
export function ChannelChip({
  channel,
  showsLogo,
}: {
  channel: LiveTVChannel;
  /** Off where the picture is the channel's logo already. */
  showsLogo: boolean;
}) {
  const [logoLabels] = useLogoLabels();
  if (logoLabels && channel.logoURL) {
    // The picture is the logo already, and says enough by itself.
    if (!showsLogo) return null;
    return (
      <span className="astrid-channel-chip" role="img" aria-label={channel.name}>
        <ChannelLogo channel={channel} size="label" fallback={<ChannelName channel={channel} />} />
      </span>
    );
  }
  return (
    <span className="astrid-channel-chip">
      {showsLogo && channel.logoURL ? <ChannelLogo channel={channel} size="xs" /> : null}
      <ChannelName channel={channel} />
    </span>
  );
}
