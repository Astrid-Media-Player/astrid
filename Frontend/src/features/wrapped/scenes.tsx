import { capitalizeTerm, type LibraryTerms, useLibraryTerms } from "../../libraryTerms";
import { useEffect, useState, type CSSProperties, type ReactNode } from "react";
import type { WrappedReport, WrappedTitle } from "../../bridge/types";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { formatClock, formatCount, formatDate, t } from "../../i18n";
import {
  dayCount,
  duration,
  episodeCount,
  instantDay,
  monthName,
  weekdayName,
} from "./wrappedText";
import { prefersReducedMotion } from "../../utils/reducedMotion";

export type Tone = "pink" | "yellow" | "violet" | "lime" | "orange" | "blue" | "teal" | "red";

/** One screen of the story. Silo leaves out highlights the year did not earn,
 * and their scenes are left out with them. */
export interface Scene {
  id: string;
  tone: Tone;
  seconds: number;
  content: ReactNode;
}

const style = (values: Record<`--${string}`, string | number>) => values as CSSProperties;

export function Poster({
  title,
  className,
  vars,
}: {
  title: Pick<WrappedTitle, "title" | "posterUrl">;
  className?: string;
  vars?: Record<`--${string}`, string | number>;
}) {
  const [failed, setFailed] = useState<string>();
  const url = title.posterUrl;
  return (
    <span
      className={["wrapped-poster", className].filter(Boolean).join(" ")}
      style={vars && style(vars)}
      aria-hidden="true"
    >
      {url && failed !== url ? (
        <ArtworkImage src={url} kind="poster" onError={() => setFailed(url)} />
      ) : (
        <b>{title.title}</b>
      )}
    </span>
  );
}

/** Every title the report shows, once each, those with artwork first. */
export function castOf(report: WrappedReport): WrappedTitle[] {
  const all = [
    ...(report.topMovies ?? []),
    ...(report.topSeries ?? []),
    ...(report.monthlyWinners ?? []),
    ...(report.actorWorks ?? []),
    report.firstTitle,
    report.latestTitle,
    report.episodeRun,
    report.rewatch,
    report.genreTitle,
    report.decadeTitle,
    report.streakTitle,
    report.premiereTitle,
    report.seasonTitle,
    report.originTitle,
  ].filter((title): title is WrappedTitle => title !== undefined);
  const unique = [...new Map(all.map((title) => [title.posterUrl ?? title.title, title])).values()];
  const pictured = unique.filter((title) => title.posterUrl);
  return pictured.length ? pictured : unique;
}

/** `count` titles, going round the cast again when it is too short. */
export function fill(cast: WrappedTitle[], count: number, from = 0): WrappedTitle[] {
  if (!cast.length) return [];
  return Array.from({ length: count }, (_, i) => cast[(i + from) % cast.length]!);
}

const CONFETTI = ["#ffd60a", "#ff3d8b", "#2fe6c8", "#5b8cff", "#c6ff3d", "#ffffff"];

/** Scattered by the golden angle, so it looks random and always looks the same. */
export function Confetti({ pieces = 60 }: { pieces?: number }) {
  return (
    <span className="wrapped-confetti" aria-hidden="true">
      {Array.from({ length: pieces }, (_, i) => (
        <i
          key={i}
          style={style({
            "--x": `${(i * 61.8) % 100}vw`,
            "--drift": `${((i * 37) % 24) - 12}vw`,
            "--turn": `${360 + ((i * 137) % 720)}deg`,
            "--wait": `${(i % 12) * 0.12}s`,
            "--fall": `${2.8 + (i % 5) * 0.45}s`,
            "--colour": CONFETTI[i % CONFETTI.length]!,
          })}
        />
      ))}
    </span>
  );
}

function PosterWall({ cast }: { cast: WrappedTitle[] }) {
  return (
    <span className="wrapped-wall" aria-hidden="true">
      {[0, 1, 2, 3].map((row) => {
        const line = fill(cast, 8, row * 3);
        return (
          <span key={row} className="wrapped-wall__row">
            {[...line, ...line].map((title, i) => (
              <Poster key={i} title={title} />
            ))}
          </span>
        );
      })}
    </span>
  );
}

/** A number that races up to its value. Only the final value is announced. */
function CountUp({ value }: { value: number }) {
  const [shown, setShown] = useState(() => (prefersReducedMotion() ? value : 0));
  useEffect(() => {
    if (prefersReducedMotion()) return;
    let started: number | undefined;
    let frame = requestAnimationFrame(function step(now) {
      started ??= now;
      const progress = Math.min(1, (now - started) / 1800);
      setShown(value * (1 - (1 - progress) ** 4));
      if (progress < 1) frame = requestAnimationFrame(step);
    });
    return () => cancelAnimationFrame(frame);
  }, [value]);
  return (
    <>
      <span aria-hidden="true">{formatCount(shown)}</span>
      <span className="astrid-visually-hidden">{formatCount(value)}</span>
    </>
  );
}

/** Text that bounces in, `order` beats after the scene starts. */
function Line({
  order = 0,
  big = false,
  children,
}: {
  order?: number;
  big?: boolean;
  children: ReactNode;
}) {
  return (
    <p className={big ? "wrapped-big" : "wrapped-line"} style={style({ "--order": order })}>
      {children}
    </p>
  );
}

function Sticker({ order, children }: { order: number; children: ReactNode }) {
  return (
    <span className="wrapped-sticker" style={style({ "--order": order })}>
      {children}
    </span>
  );
}

function TimeScene({ report, cast }: { report: WrappedReport; cast: WrappedTitle[] }) {
  const terms = useLibraryTerms();
  const inHours = report.watchSeconds >= 3600;
  const amount = Math.max(1, Math.round(report.watchSeconds / (inHours ? 3600 : 60)));
  const wholeDays = Math.round(report.watchSeconds / 86_400);
  return (
    <>
      <PosterWall cast={cast} />
      <div className="wrapped-centre">
        <Line>{t("You pressed play and stayed for")}</Line>
        <p className="wrapped-giant">
          <CountUp value={amount} />
          <small>
            {inHours
              ? t("{count, plural, one {hour} other {hours}}", { count: amount })
              : t("{count, plural, one {minute} other {minutes}}", { count: amount })}
          </small>
        </p>
        {wholeDays >= 2 ? (
          <Line order={5}>
            {t("That is about {days} days, back to back.", { days: formatCount(wholeDays) })}
          </Line>
        ) : null}
        <div className="wrapped-stickers">
          <Sticker order={7}>
            {t("{count} {library}", {
              count: formatCount(report.movies),
              library: report.movies === 1 ? terms.movies.singular : terms.movies.plural,
            })}
          </Sticker>
          <Sticker order={8}>{episodeCount(report.episodes)}</Sticker>
          <Sticker order={9}>
            {t("{count, plural, one {# active day} other {# active days}}", {
              count: formatCount(report.activeDays),
            })}
          </Sticker>
          {report.estimated ? <Sticker order={10}>{t("Partly estimated")}</Sticker> : null}
        </div>
      </div>
    </>
  );
}

function MonthsScene({ report }: { report: WrappedReport }) {
  const most = Math.max(...report.months, 1);
  const peak = report.months.indexOf(most);
  return (
    <div className="wrapped-stack">
      <Line big>
        {peak >= 0
          ? t("{month} was your blockbuster", { month: monthName(peak + 1, "long") })
          : t("Your year, month by month")}
      </Line>
      <ol className="wrapped-skyline">
        {report.months.map((seconds, i) => {
          const winner = report.monthlyWinners?.find((title) => title.month === i + 1);
          return (
            <li key={i} style={style({ "--order": i, "--share": seconds / most })}>
              <span className="wrapped-skyline__plot" aria-hidden="true">
                <span className="wrapped-skyline__tower">
                  {winner ? <Poster title={winner} /> : null}
                  <i />
                </span>
              </span>
              <strong>{monthName(i + 1, "short")}</strong>
              <small>{seconds > 0 ? duration(seconds) : "–"}</small>
              {winner ? <span className="astrid-visually-hidden">{winner.title}</span> : null}
            </li>
          );
        })}
      </ol>
    </div>
  );
}

function BookendsScene({ first, latest }: { first?: WrappedTitle; latest?: WrappedTitle }) {
  const ends = [
    { title: first, label: t("It began with") },
    { title: latest, label: t("Most recently") },
  ];
  return (
    <div className="wrapped-bookends">
      {ends.map(({ title, label }, i) =>
        title ? (
          <section key={label} style={style({ "--order": i * 3 })}>
            <Poster title={title} />
            <div>
              <Line order={i * 3 + 1}>{label}</Line>
              <Line order={i * 3 + 2} big>
                {title.title}
              </Line>
              {title.day ? <Sticker order={i * 3 + 3}>{formatDate(title.day)}</Sticker> : null}
            </div>
          </section>
        ) : null,
      )}
    </div>
  );
}

function PodiumScene({ titles }: { titles: WrappedTitle[] }) {
  const terms = useLibraryTerms();
  return (
    <div className="wrapped-stack">
      <span className="wrapped-rays" aria-hidden="true" />
      <Line>{t("Your {library} of the year", { library: terms.movies.singular })}</Line>
      <Line order={1} big>
        {titles[0]?.title}
      </Line>
      <ol className="wrapped-podium">
        {titles.map((title, i) => (
          // The winner lands last, in the middle.
          <li key={title.title} data-place={i + 1} style={style({ "--order": 4 - i })}>
            <Poster title={title} />
            <span className="wrapped-podium__step">
              <b>{i + 1}</b>
              <strong>{title.title}</strong>
              {title.watchSeconds !== undefined ? (
                <small>{duration(title.watchSeconds)}</small>
              ) : null}
            </span>
          </li>
        ))}
      </ol>
    </div>
  );
}

function FanScene({ titles }: { titles: WrappedTitle[] }) {
  const terms = useLibraryTerms();
  return (
    <div className="wrapped-split">
      <div className="wrapped-fan">
        {[...titles].reverse().map((title, i) => {
          const place = titles.length - 1 - i;
          return (
            <Poster
              key={title.title}
              title={title}
              vars={{ "--order": i, "--lean": `${[0, 17, -17][place] ?? 0}deg` }}
            />
          );
        })}
      </div>
      <div>
        <Line order={2}>
          {t("The {library} you could not leave", { library: terms.shows.singular })}
        </Line>
        <Line order={3} big>
          {titles[0]?.title}
        </Line>
        <ol className="wrapped-ranks">
          {titles.map((title, i) => (
            <li key={title.title} style={style({ "--order": i + 5 })}>
              <b>{i + 1}</b>
              <span>
                <strong>{title.title}</strong>
                <small>
                  {[
                    title.watchSeconds !== undefined && duration(title.watchSeconds),
                    title.episodes !== undefined && episodeCount(title.episodes),
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </small>
              </span>
            </li>
          ))}
        </ol>
      </div>
    </div>
  );
}

function BingeScene({ title }: { title: WrappedTitle }) {
  const cards = Math.min(title.episodes ?? 3, 12);
  return (
    <div className="wrapped-stack">
      <Line>{t("Just one more, you said")}</Line>
      <Line order={1} big>
        {t("{episodes} in one day", { episodes: episodeCount(title.episodes ?? 0) })}
      </Line>
      <span className="wrapped-deck" aria-hidden="true" style={style({ "--cards": cards })}>
        {Array.from({ length: cards }, (_, i) => (
          <Poster key={i} title={title} vars={{ "--order": i, "--at": i }} />
        ))}
      </span>
      <div className="wrapped-stickers">
        <Sticker order={8}>{title.title}</Sticker>
        {title.day ? <Sticker order={9}>{formatDate(title.day)}</Sticker> : null}
      </div>
    </div>
  );
}

function RewatchScene({ title }: { title: WrappedTitle }) {
  const watches = title.watches ?? 2;
  const copies = Math.min(Math.max(watches * 2, 6), 10);
  return (
    <>
      <span className="wrapped-orbit" aria-hidden="true">
        {Array.from({ length: copies }, (_, i) => (
          <Poster key={i} title={title} vars={{ "--angle": `${(360 / copies) * i}deg` }} />
        ))}
      </span>
      <div className="wrapped-centre">
        <Line>{t("And again. And again.")}</Line>
        <p className="wrapped-giant">{t("×{count}", { count: formatCount(watches) })}</p>
        <Line order={3} big>
          {title.title}
        </Line>
      </div>
    </>
  );
}

function ActorScene({ report }: { report: WrappedReport }) {
  const name = report.actor ?? "";
  const works = report.actorWorks ?? [];
  return (
    <div className="wrapped-split">
      <div className="wrapped-star">
        <span className="wrapped-rays" aria-hidden="true" />
        {works.map((work, i) => (
          <Poster key={work.title} title={work} vars={{ "--order": i + 3, "--corner": i }} />
        ))}
        <Poster
          className="wrapped-star__face"
          title={{ title: name, posterUrl: report.actorPhotoUrl }}
        />
      </div>
      <div>
        <Line order={2}>{t("You kept bumping into")}</Line>
        <Line order={3} big>
          {name}
        </Line>
        {report.actorTitles !== undefined ? (
          <Sticker order={5}>
            {t("{count, plural, one {# title} other {# titles}}", {
              count: formatCount(report.actorTitles),
            })}
          </Sticker>
        ) : null}
        {works.length ? <Line order={6}>{works.map((work) => work.title).join(", ")}</Line> : null}
      </div>
    </div>
  );
}

function TasteScene({ report }: { report: WrappedReport }) {
  return (
    <div className="wrapped-halves">
      {report.genre ? (
        <section>
          {report.genreTitle ? <Poster title={report.genreTitle} /> : null}
          <Line order={1}>{t("Your flavour")}</Line>
          <Line order={2} big>
            {report.genre}
          </Line>
          {report.genreTitle ? <Sticker order={4}>{report.genreTitle.title}</Sticker> : null}
        </section>
      ) : null}
      {report.decade !== undefined ? (
        <section>
          {report.decadeTitle ? <Poster title={report.decadeTitle} /> : null}
          <Line order={3}>{t("Your decade")}</Line>
          <Line order={4} big>
            {t("{decade}s", { decade: String(report.decade) })}
          </Line>
          {report.decadeTitle ? <Sticker order={6}>{report.decadeTitle.title}</Sticker> : null}
        </section>
      ) : null}
    </div>
  );
}

function Clock({ hour }: { hour: number }) {
  return (
    <svg className="wrapped-clock" viewBox="0 0 100 100" aria-hidden="true">
      <circle cx="50" cy="50" r="46" />
      {Array.from({ length: 12 }, (_, i) => (
        <path key={i} d="M50 10v7" transform={`rotate(${i * 30} 50 50)`} />
      ))}
      <path className="wrapped-clock__minute" d="M50 50V18" />
      <path
        className="wrapped-clock__hour"
        d="M50 50V29"
        style={style({ "--hour": `${(hour % 12) * 30}deg` })}
      />
    </svg>
  );
}

interface Fact {
  id: string;
  label: string;
  value: string;
  detail?: string;
  art?: ReactNode;
}

function FactsScene({ heading, facts }: { heading: string; facts: Fact[] }) {
  return (
    <div className="wrapped-stack">
      <Line big>{heading}</Line>
      <ul className="wrapped-facts" data-count={facts.length}>
        {facts.map((fact, i) => (
          <li key={fact.id} style={style({ "--order": i + 1 })}>
            {fact.art}
            <span>
              <small>{fact.label}</small>
              <strong>{fact.value}</strong>
              {fact.detail ? <small>{fact.detail}</small> : null}
            </span>
          </li>
        ))}
      </ul>
    </div>
  );
}

function rhythmFacts(report: WrappedReport): Fact[] {
  const facts: Fact[] = [];
  if (report.usualHour !== undefined) {
    facts.push({
      id: "hour",
      label: t("Showtime"),
      value: t("Around {time}", {
        time: formatClock(new Date(2024, 0, 1, report.usualHour).getTime()),
      }),
      art: <Clock hour={report.usualHour} />,
    });
  }
  if (report.weekday !== undefined) {
    facts.push({
      id: "weekday",
      label: t("Favourite day"),
      value: weekdayName(report.weekday),
      detail: report.weekdaySeconds !== undefined ? duration(report.weekdaySeconds) : undefined,
    });
  }
  if (report.longestStreak !== undefined) {
    facts.push({
      id: "streak",
      label: t("Longest streak"),
      value: dayCount(report.longestStreak),
      detail: report.streakStart
        ? t("From {date}", { date: formatDate(report.streakStart) })
        : undefined,
      art: report.streakTitle ? <Poster title={report.streakTitle} /> : undefined,
    });
  }
  if (report.busiestDay) {
    facts.push({
      id: "busiest",
      label: t("Biggest day"),
      value: formatDate(report.busiestDay),
      detail: duration(report.busiestDaySeconds),
    });
  }
  return facts;
}

function curiousFacts(report: WrappedReport, terms: LibraryTerms): Fact[] {
  const facts: Fact[] = [];
  const { seasonTitle, premiereTitle } = report;
  if (seasonTitle) {
    facts.push({
      id: "season",
      label: t("Fastest season"),
      value: seasonTitle.title,
      detail: [
        report.seasonNumber !== undefined &&
          t("Season {season}", { season: String(report.seasonNumber) }),
        seasonTitle.episodes !== undefined && episodeCount(seasonTitle.episodes),
        report.seasonDays !== undefined && dayCount(report.seasonDays),
      ]
        .filter(Boolean)
        .join(" · "),
      art: <Poster title={seasonTitle} />,
    });
  }
  if (report.premiereEpisodes) {
    facts.push({
      id: "premieres",
      label: t("Watched the day they aired"),
      value: episodeCount(report.premiereEpisodes),
      detail: premiereTitle?.title,
      art: premiereTitle ? <Poster title={premiereTitle} /> : undefined,
    });
  }
  if (report.series) {
    facts.push({
      id: "series",
      label: t("{library} you tuned in to", { library: capitalizeTerm(terms.shows.plural) }),
      value: formatCount(report.series),
      detail: report.seriesSampled
        ? t("{count} got just one episode", { count: formatCount(report.seriesSampled) })
        : undefined,
    });
  }
  return facts;
}

const importNames: Record<string, string> = { plex: "Plex", emby: "Emby", jellyfin: "Jellyfin" };

function OriginScene({ report }: { report: WrappedReport }) {
  return (
    <div className="wrapped-split">
      {report.originTitle ? (
        <div className="wrapped-polaroid">
          <Poster title={report.originTitle} />
          <strong>{report.originTitle.title}</strong>
        </div>
      ) : null}
      <div>
        <Line order={1}>{t("Where it all started")}</Line>
        <Line order={2} big>
          {instantDay(report.firstWatchedAt)}
        </Line>
        <Line order={3}>{t("The first thing you watched on this server.")}</Line>
        <div className="wrapped-stickers">
          {report.imports.map((item, i) => (
            <Sticker key={item.source} order={5 + i}>
              {t("{service} history arrived {date}", {
                service: importNames[item.source] ?? item.source,
                date: instantDay(item.completedAt),
              })}
            </Sticker>
          ))}
        </div>
      </div>
    </div>
  );
}

export function buildScenes(
  report: WrappedReport,
  cast: WrappedTitle[],
  terms: LibraryTerms,
): Scene[] {
  const scenes: Scene[] = [];
  const add = (id: string, tone: Tone, seconds: number, content: ReactNode) =>
    scenes.push({ id, tone, seconds, content });
  const { topMovies, topSeries, episodeRun, rewatch, firstTitle, latestTitle } = report;

  add("time", "violet", 9, <TimeScene report={report} cast={cast} />);
  add("months", "yellow", 10, <MonthsScene report={report} />);
  if (firstTitle || latestTitle) {
    add("bookends", "teal", 8, <BookendsScene first={firstTitle} latest={latestTitle} />);
  }
  if (topMovies?.length) add("films", "red", 9, <PodiumScene titles={topMovies} />);
  if (topSeries?.length) add("series", "blue", 9, <FanScene titles={topSeries} />);
  if (episodeRun) add("binge", "orange", 7, <BingeScene title={episodeRun} />);
  if (rewatch) add("rewatch", "pink", 7, <RewatchScene title={rewatch} />);
  if (report.actor) add("actor", "lime", 8, <ActorScene report={report} />);
  if (report.genre || report.decade !== undefined) {
    add("taste", "violet", 8, <TasteScene report={report} />);
  }
  const rhythm = rhythmFacts(report);
  if (rhythm.length) {
    add("rhythm", "teal", 9, <FactsScene heading={t("You have a rhythm")} facts={rhythm} />);
  }
  const curious = curiousFacts(report, terms);
  if (curious.length) {
    add("curious", "orange", 9, <FactsScene heading={t("While we are at it")} facts={curious} />);
  }
  if (instantDay(report.firstWatchedAt) || report.imports.length) {
    add("origin", "yellow", 8, <OriginScene report={report} />);
  }
  return scenes;
}
