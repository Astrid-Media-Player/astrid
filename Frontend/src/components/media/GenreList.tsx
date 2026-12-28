import { Fragment, useEffect, useRef, useState } from "react";
import { t } from "../../i18n";
import { MetadataLink } from "./MetadataLink";

/** More genres than this are folded away until asked for. */
const SHOWN = 2;

/** A title's genres in its facts line. Give it a key per title, so that each starts folded. */
export function GenreList({
  genres,
  onSelect,
}: {
  genres: string[];
  /** Makes each genre a link. */
  onSelect?: (genre: string) => void;
}) {
  const [expanded, setExpanded] = useState(false);
  const list = useRef<HTMLSpanElement>(null);
  // The button that was pressed is gone, so focus goes to what it revealed.
  useEffect(() => {
    if (expanded) list.current?.querySelectorAll("button")[SHOWN]?.focus();
  }, [expanded]);
  if (genres.length === 0) return null;
  return (
    <span className="astrid-detail__genres" ref={list}>
      {(expanded ? genres : genres.slice(0, SHOWN)).map((genre, index) => (
        <Fragment key={`${genre}-${index}`}>
          {index > 0 ? ", " : null}
          {onSelect ? <MetadataLink onSelect={() => onSelect(genre)}>{genre}</MetadataLink> : genre}
        </Fragment>
      ))}
      {!expanded && genres.length > SHOWN && (
        <>
          {" "}
          <button
            type="button"
            className="astrid-detail__genre-toggle"
            onClick={() => setExpanded(true)}
          >
            {t("and more")}
          </button>
        </>
      )}
    </span>
  );
}
