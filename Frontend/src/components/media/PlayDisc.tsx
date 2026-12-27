import { Icon } from "../common/Icon";

/** Marks a thumbnail that is itself the play button. */
export function PlayDisc() {
  return (
    <span className="astrid-play-disc" aria-hidden="true">
      <PlayDiscIcon />
    </span>
  );
}

/** The disc's triangle, for a card whose disc is a button of its own. */
export function PlayDiscIcon() {
  return <Icon name="play" size={18} weight="fill" />;
}
