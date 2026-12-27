import { Fragment, useState } from "react";
import { t } from "../../i18n";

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
  if (genres.length === 0) return null;
  return (
    <span className="astrid-detail__genres">
      {(expanded ? genres : genres.slice(0, SHOWN)).map((genre, index) => (
        <Fragment key={`${genre}-${index}`}>
          {index > 0 ? ", " : null}
          {onSelect ? (
            <button type="button" className="astrid-detail__genre" onClick={() => onSelect(genre)}>
              {genre}
            </button>
          ) : (
            genre
          )}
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
