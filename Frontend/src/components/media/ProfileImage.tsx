import { useEffect, useState, type ReactNode } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands, Events } from "../../bridge/types";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";

/** Keep initials visible until this exact profile photo has decoded. */
export function ProfileImage({
  id,
  url,
  fallback,
  className,
}: {
  id?: string;
  url?: string;
  fallback: ReactNode;
  className?: string;
}) {
  const bridge = useBridge();
  const [photo, setPhoto] = useState<{ id: string; url: string; src: string }>();
  const [retry, setRetry] = useState(0);
  const src = photo?.id === id && photo?.url === url ? photo?.src : undefined;
  useBridgeEvent(Events.connectionRestored, () => {
    if (!src) setRetry((value) => value + 1);
  });
  useEffect(() => {
    let current = true;
    setPhoto(undefined);
    if (!id || !url) return;
    bridge
      .send<string | null>(Commands.profilePhoto, { profileID: id })
      .then(async (data) => {
        if (!data || !current) return;
        const image = new Image();
        image.src = data;
        await image.decode();
        if (current) setPhoto({ id, url, src: data });
      })
      .catch(() => {
        /* Initials remain available. */
      });
    return () => {
      current = false;
    };
  }, [bridge, id, url, retry]);
  return src ? (
    <img
      src={src}
      alt=""
      draggable={false}
      className={className}
      onError={() => setPhoto(undefined)}
    />
  ) : (
    <>{fallback}</>
  );
}
