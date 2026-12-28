import { ExpandableText } from "../../components/common/ExpandableText";
import { GridSkeleton } from "../../components/media/CardSkeleton";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { Commands } from "../../bridge/types";
import type { CatalogCardPayload, PersonState } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useTitleSelection } from "../selection/useTitleSelection";
import { useCommandState } from "../../hooks/useCommandState";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { usePlaybackChangeRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { PosterGrid } from "../../components/media/PosterCard";
import { StateView } from "../../components/common/StateView";
import { Skeleton, SkeletonText } from "../../components/common/Skeleton";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
import { t } from "../../i18n";

type ExternalLinkKind = "website" | "imdb" | "tmdb" | "tvdb";
type ExternalLink = { id: ExternalLinkKind; label: string; url: string };

function BrandMark({ kind }: { kind: ExternalLinkKind }) {
  // Homepage: a neutral globe (no external-link glyph).
  if (kind === "website") return <Icon name="globe" size={19} />;

  // Brand marks sourced from Simple Icons (https://simpleicons.org), CC0 1.0.
  // Rendered in their official brand colours, matching the TheTVDB logo.
  if (kind === "imdb") {
    // IMDb wordmark only (no outer badge) from Simple Icons, CC0 1.0.
    return (
      <svg
        viewBox="0 0 20 10"
        width="26"
        height="14"
        aria-hidden="true"
        focusable="false"
        fill="#F5C518"
      >
        <path d="M1.9055 0.2603v7.3636H0V0.2603h1.9055zm6.5367 0v7.3636H6.7808v-4.9704l-.6711 4.9704H4.9231l-.6986-4.8618-.0066 4.8618h-1.668V0.2603h2.468c.0748.4476.1492.9694.2307 1.5734l.2712 1.8713.4407-3.4447h2.4817zm2.9772 1.3289c.0742.0404.122.108.1417.2034.0279.0953.0345.3118.0345.6442v2.8548c0 .4881-.0345.7867-.0955.8954-.0609.1152-.2304.1695-.5018.1695V1.5211c.204 0 .3457.0205.4211.0681zm-.0211 6.0347c.4543 0 .8006-.0265 1.0245-.0742.2304-.0477.4204-.1357.5694-.2648.1556-.1218.2642-.298.3251-.5219.0611-.2238.1021-.6648.1021-1.3224v-2.5832c0-.6986-.0271-1.1668-.0742-1.4039-.041-.237-.1431-.4543-.3126-.6437-.1695-.1973-.4198-.3324-.7456-.421-.3191-.0808-.8542-.1285-1.7694-.1285H9.0851v7.3636h2.3051zm5.14-1.7827c0 .3523-.0199.5762-.0544.6708-.033.0947-.1894.1424-.3046.1424-.1086 0-.19-.0477-.2238-.1351-.041-.0887-.0609-.2986-.0609-.6238v-1.9469c0-.3324.0199-.5423.0543-.6237.0338-.0808.1086-.122.2171-.122.1153 0 .2709.0412.3114.1425.041.0947.0609.2986.0609.6032v1.8926zm-2.4747-5.5809v7.3636h1.7157l.1152-.4675c.1556.1894.3251.3324.5152.4271.1828.0881.4608.1357.678.1357.3047 0 .5629-.0748.7802-.237.2165-.1562.3589-.3462.4198-.5628.0543-.2173.0887-.543.0887-.9841v-2.0675c0-.4409-.0139-.7324-.0344-.8681-.0199-.1357-.0742-.2781-.1695-.4204-.1021-.1425-.2437-.251-.4272-.3325-.1834-.0742-.3999-.1152-.6576-.1152-.2172 0-.4952.0477-.6846.1285-.1835.0887-.353.2238-.5086.4007V0.2603h-1.8309z" />
      </svg>
    );
  }
  if (kind === "tmdb") {
    return (
      <svg
        viewBox="0 0 24 24"
        width="22"
        height="22"
        aria-hidden="true"
        focusable="false"
        fill="#01B4E4"
      >
        <path d="M6.62 12a2.291 2.291 0 0 1 2.292-2.295h-.013A2.291 2.291 0 0 1 11.189 12a2.291 2.291 0 0 1-2.29 2.291h.013A2.291 2.291 0 0 1 6.62 12zm10.72-4.062h4.266a2.291 2.291 0 0 0 2.29-2.291 2.291 2.291 0 0 0-2.29-2.296H17.34a2.291 2.291 0 0 0-2.291 2.296 2.291 2.291 0 0 0 2.29 2.29zM2.688 20.645h8.285a2.291 2.291 0 0 0 2.291-2.292 2.291 2.291 0 0 0-2.29-2.295H2.687a2.291 2.291 0 0 0-2.291 2.295 2.291 2.291 0 0 0 2.29 2.292zm10.881-6.354h.81l1.894-4.586H15.19l-1.154 3.008h-.013l-1.135-3.008h-1.154zm4.208 0h1.011V9.705h-1.011zm2.878 0h3.235v-.93h-2.223v-.933h1.99v-.934h-1.99v-.855h2.107v-.934h-3.112zM1.31 7.941h1.01V4.247h1.31v-.895H0v.895h1.31zm3.747 0h1.011V5.959h1.958v1.984h1.011v-4.59h-1.01v1.711H6.061V3.351H5.057zm5.348 0h3.242v-.933H11.41v-.934h1.99v-.933h-1.99v-.856h2.107v-.934h-3.112zM.162 14.296h1.005v-3.52h.013l1.167 3.52h.765l1.206-3.52h.013v3.52h1.011v-4.59H3.82L2.755 12.7h-.013L1.686 9.705H.156zm14.534 6.353h1.641a3.188 3.188 0 0 0 .98-.149 2.531 2.531 0 0 0 .824-.437 2.123 2.123 0 0 0 .567-.713 2.193 2.193 0 0 0 .223-.983 2.399 2.399 0 0 0-.218-1.07 1.958 1.958 0 0 0-.586-.716 2.405 2.405 0 0 0-.873-.392 4.349 4.349 0 0 0-1.046-.13h-1.519zm1.013-3.656h.596a2.26 2.26 0 0 1 .606.08 1.514 1.514 0 0 1 .503.244 1.167 1.167 0 0 1 .34.412 1.28 1.28 0 0 1 .13.587 1.546 1.546 0 0 1-.13.658 1.127 1.127 0 0 1-.347.433 1.41 1.41 0 0 1-.518.238 2.797 2.797 0 0 1-.649.07h-.538zm4.686 3.656h1.88a2.997 2.997 0 0 0 .613-.064 1.735 1.735 0 0 0 .554-.214 1.221 1.221 0 0 0 .402-.39 1.105 1.105 0 0 0 .155-.606 1.188 1.188 0 0 0-.071-.415 1.01 1.01 0 0 0-.204-.34 1.087 1.087 0 0 0-.317-.24 1.297 1.297 0 0 0-.413-.13v-.012a1.203 1.203 0 0 0 .575-.366.962.962 0 0 0 .216-.648 1.081 1.081 0 0 0-.149-.603 1.022 1.022 0 0 0-.389-.354 1.673 1.673 0 0 0-.54-.169 4.463 4.463 0 0 0-.6-.041h-1.712zm1.011-3.734h.687a1.4 1.4 0 0 1 .24.022.748.748 0 0 1 .22.075.432.432 0 0 1 .16.147.418.418 0 0 1 .061.236.47.47 0 0 1-.055.233.433.433 0 0 1-.146.156.62.62 0 0 1-.204.084 1.058 1.058 0 0 1-.23.026h-.745zm0 1.835h.765a1.96 1.96 0 0 1 .266.02 1.015 1.015 0 0 1 .26.07.519.519 0 0 1 .204.152.406.406 0 0 1 .08.26.481.481 0 0 1-.06.253.519.519 0 0 1-.16.168.62.62 0 0 1-.217.09 1.155 1.155 0 0 1-.237.027H21.4z" />
      </svg>
    );
  }
  // TheTVDB logo (provided by user).
  return (
    <svg
      width="28"
      height="15"
      viewBox="0 0 100 54"
      aria-hidden="true"
      focusable="false"
      xmlns="http://www.w3.org/2000/svg"
    >
      <g stroke="none" strokeWidth="1" fill="none" fillRule="evenodd">
        <path
          d="M0,5.09590006 C0,1.81024006 2.9636,-0.441498938 6.46228,0.0733078623 L6.46228,0.0733078623 L52.10124,6.03470006 C54.15254,6.33652006 55.78724,8.54666006 55.78724,10.9536001 L55.78724,10.9536001 L55.78654,17.1835001 C51.94104,19.7605001 49.42044,24.0737001 49.42044,28.9596001 C49.42044,33.8924001 51.87974,38.1680001 55.78724,40.7361001 L55.78724,40.7361001 L55.78724,43.4756001 C55.78724,45.8825001 54.15254,48.0927001 52.10124,48.3945001 L52.10124,48.3945001 L11.60314,53.9266001 C8.10444,54.4417001 5.14084,52.1897001 5.14084,48.9040001 L5.14084,48.9040001 Z M19.68044,10.8218001 L13.66114,10.8218001 L13.66114,18.7064001 L9.84244,18.7064001 L9.84244,23.2621001 L13.66114,23.2621001 L13.66114,32.0227001 C13.4846091,37.5274601 15.6467584,39.9923503 20.6149401,40.0386142 L25.25134,40.0387001 L25.25134,35.4830001 L22.87064,35.4830001 C20.17484,35.3516001 19.59134,34.5631001 19.68074,31.0149001 L19.68074,23.2617001 L27.08014,23.2617001 L33.93424,40.0384001 L40.40294,40.0384001 L49.83694,18.7061001 L43.45734,18.7061001 L37.34794,33.3806001 L31.77694,18.7064001 L19.68044,18.7064001 L19.68044,10.8218001 Z"
          fill="#6CD591"
          fillRule="nonzero"
        />
        <path
          d="M88.60974,18.2771001 C92.51784,18.2771001 95.12314,19.2407001 97.09994,21.4310001 C98.71734,23.1831001 99.57074,25.7677001 99.57074,28.6584001 C99.57074,32.8634001 97.86394,36.1487001 94.76414,38.0323001 C92.74234,39.2590001 90.99054,39.6094001 87.03734,39.6094001 L77.24404,39.6094001 L77.24404,10.3925001 L83.26404,10.3925001 L83.26404,18.2771001 L88.60974,18.2771001 Z M83.26404,35.0537001 L87.71094,35.0537001 C91.26004,35.0537001 93.41634,32.6884001 93.41634,28.8334001 C93.41634,24.8035001 91.52964,22.8324001 87.71094,22.8324001 L83.26404,22.8324001 L83.26404,35.0537001 Z"
          fill="#FFFFFF"
          fillRule="nonzero"
        />
        <path
          d="M68.01354,10.3925001 L74.03354,10.3925001 L74.03354,39.6094001 L63.65594,39.6094001 C59.43354,39.6094001 57.41174,38.9962001 55.25524,37.1126001 C53.05394,35.1416001 51.93124,32.3384001 51.93124,28.7898001 C51.93124,25.1102001 53.14404,22.3070001 55.70494,20.2481001 C57.32204,18.9342001 59.52364,18.2771001 62.35354,18.2771001 L68.01384,18.2771001 L68.01384,10.3925001 L68.01354,10.3925001 Z M68.01354,22.8327001 L63.65594,22.8327001 C60.15224,22.8327001 58.04064,25.0667001 58.04064,28.7898001 C58.04064,32.6884001 60.19654,35.0537001 63.65594,35.0537001 L68.01354,35.0537001 L68.01354,22.8327001 Z"
          fill="#FFFFFF"
          fillRule="nonzero"
        />
      </g>
    </svg>
  );
}

function yearFromDate(date: string): string | undefined {
  const m = /^(\d{4})/.exec(date);
  return m?.[1];
}

function yearsLabel(birthDate: string, deathDate: string): string | undefined {
  const born = yearFromDate(birthDate);
  const died = yearFromDate(deathDate);
  if (born && died) return `${born}\u2013${died}`;
  if (born) return born;
  return undefined;
}

function safeHttpURL(value: string | undefined): string | undefined {
  const trimmed = value?.trim() ?? "";
  if (!trimmed) return undefined;
  try {
    const url = new URL(trimmed);
    if (url.protocol !== "https:" && url.protocol !== "http:") return undefined;
    return url.toString();
  } catch {
    return undefined;
  }
}

function externalLinks(detail: NonNullable<PersonState["person"]>): ExternalLink[] {
  const links: ExternalLink[] = [];
  const homepage = safeHttpURL(detail.homepage);
  if (homepage) {
    links.push({ id: "website", label: t("Open website"), url: homepage });
  }
  const imdb = detail.imdbID?.trim() ?? "";
  if (imdb) {
    links.push({
      id: "imdb",
      label: t("Open on IMDb"),
      url: `https://www.imdb.com/name/${encodeURIComponent(imdb)}/`,
    });
  }
  const tmdb = detail.tmdbID?.trim() ?? "";
  if (tmdb) {
    links.push({
      id: "tmdb",
      label: t("Open on TMDB"),
      url: `https://www.themoviedb.org/person/${encodeURIComponent(tmdb)}`,
    });
  }
  const tvdb = detail.tvdbID?.trim() ?? "";
  if (tvdb) {
    links.push({
      id: "tvdb",
      label: t("Open on TheTVDB"),
      url: `https://thetvdb.com/people/${encodeURIComponent(tvdb)}`,
    });
  }
  return links;
}

export function PersonScreen({
  personID,
  name,
  openTitle,
  onOpenHome,
  playCard,
  playFromBeginning,
  toggleFavorite,
  toggleWatchlist,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
}: {
  personID: string;
  name: string;
  openTitle: (itemID: string) => void;
  /** Unavailable person: one step back to browsing. */
  onOpenHome?: () => void;
  playCard?: (card: CatalogCardPayload) => void;
  playFromBeginning?: (card: CatalogCardPayload) => void;
  toggleFavorite?: (card: CatalogCardPayload) => void;
  toggleWatchlist?: (card: CatalogCardPayload) => void;
  /** Right-click "Edit Metadata…" when the account may curate metadata. */
  onEditMetadata?: (card: CatalogCardPayload) => void;
  onMatch?: (card: CatalogCardPayload) => void;
  /** Right-click "Refresh Metadata" (this item only) when the account may curate metadata. */
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
}) {
  const bridge = useBridge();
  const person = useCommandState<PersonState>(Commands.personDetail, { personID, name }, personID);
  // A curation write changed a title this person's filmography shows.
  useTitleChangeRefresh(() => person.refresh());
  usePlaybackChangeRefresh(() => person.refresh());

  const titles = useTitleSelection({
    items: person.data?.credits ?? [],
    scope: personID,
    canRefreshMetadata: onRefreshMetadata !== undefined,
  });

  if (person.loading && !person.data) {
    return (
      <div className="astrid-detail" role="status" aria-busy="true" aria-label={t("Loading…")}>
        <div className="astrid-person">
          <Skeleton width={220} height={330} radius={10} />
          <div className="astrid-person__text">
            <Skeleton width="50%" height={34} />
            <Skeleton width="32%" height={14} />
            <div className="astrid-person__links-skeleton" aria-hidden="true">
              <Skeleton width={38} height={38} radius={10} />
              <Skeleton width={38} height={38} radius={10} />
              <Skeleton width={38} height={38} radius={10} />
            </div>
            <SkeletonText lines={6} />
          </div>
        </div>
        <section>
          <h2 className="astrid-detail__section-title">{t("Titles")}</h2>
          <GridSkeleton />
        </section>
      </div>
    );
  }
  if (person.error) {
    return (
      <StateView
        icon="warningCircle"
        title={t("Unable to load this person")}
        detail={person.error.message}
        retry={person.reload}
      />
    );
  }
  if (!person.data) {
    return null;
  }

  if (person.data.loading === "unavailable") {
    return (
      <StateView
        icon="lock"
        title={t("This person is not available here")}
        detail={t("This profile can't see any of their titles.")}
        action={onOpenHome ? { label: t("Go to Home"), onClick: onOpenHome } : undefined}
      />
    );
  }

  const detail = person.data.person;
  const links = detail ? externalLinks(detail) : [];
  const birthplace = detail?.birthplace?.trim() ?? "";
  const years = detail ? yearsLabel(detail.birthDate ?? "", detail.deathDate ?? "") : undefined;
  const bio = detail?.biography?.trim() ?? "";

  return (
    <div className="astrid-detail">
      <div className="astrid-person">
        {detail?.photoURL ? (
          <div className="astrid-person__photo">
            <ArtworkImage
              src={detail.photoURL}
              kind="photo"
              mediaID={detail.id}
              alt=""
              draggable={false}
            />
          </div>
        ) : null}
        <div className="astrid-person__text">
          <h1 className="astrid-detail__title">{detail?.name ?? person.data.knownName}</h1>
          {birthplace || years ? (
            <div className="astrid-detail__facts astrid-person__facts">
              {birthplace ? (
                <span className="astrid-person__fact">
                  <Icon name="mapPin" size={14} />
                  <span>{birthplace}</span>
                </span>
              ) : null}
              {years ? <span className="astrid-person__fact">{years}</span> : null}
            </div>
          ) : detail?.lifeLine ? (
            <div className="astrid-detail__facts">{detail.lifeLine}</div>
          ) : null}

          {links.length > 0 ? (
            <div className="astrid-person__links" role="group" aria-label={t("External links")}>
              {links.map((link) => (
                <Tooltip key={link.id} label={link.label}>
                  <button
                    type="button"
                    className="astrid-person__link-button"
                    aria-label={link.label}
                    onClick={() => {
                      void bridge.send(Commands.openExternal, { url: link.url }).catch(() => {});
                    }}
                  >
                    <BrandMark kind={link.id} />
                  </button>
                </Tooltip>
              ))}
            </div>
          ) : null}

          {bio && <ExpandableText key={personID} className="astrid-person__bio" text={bio} />}
        </div>
      </div>

      {person.data.credits.length > 0 ? (
        <section>
          {titles.toolbar(
            <div className="astrid-page__heading">
              <h2 className="astrid-detail__section-title">{t("Titles")}</h2>
              {titles.button}
            </div>,
          )}
          <PosterGrid
            items={person.data.credits}
            onOpen={openTitle}
            onPlay={playCard}
            onPlayFromBeginning={playFromBeginning}
            onToggleFavorite={toggleFavorite}
            onToggleWatchlist={toggleWatchlist}
            onEditMetadata={onEditMetadata}
            onMatch={onMatch}
            onRefreshMetadata={onRefreshMetadata}
            selection={titles.cards}
          />
        </section>
      ) : null}
    </div>
  );
}
