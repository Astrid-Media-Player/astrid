// The one place every icon in the app comes from.
//
// Astrid uses Phosphor Icons (`@phosphor-icons/react`, MIT) — see
// THIRD_PARTY_NOTICES. No other icon family, no Lucide/Heroicons, and no
// Unicode/emoji glyphs. A screen never imports a Phosphor icon directly: it
// imports `<Icon name="…" />`, so the family and stroke weight stay consistent
// and can be swapped in one file.
import {
  Headphones,
  Bell,
  ArrowClockwise,
  ArrowCounterClockwise,
  Clock,
  Copy,
  ArrowDown,
  ArrowsDownUp,
  ArrowUp,
  BookmarkSimple,
  MonitorPlay,
  CalendarBlank,
  CaretDown,
  CaretLeft,
  CaretRight,
  CaretUp,
  Check,
  CheckCircle,
  ClockCounterClockwise,
  Shuffle,
  Crop,
  Devices,
  DotsSixVertical,
  DotsThree,
  ArrowSquareOut,
  DotsThreeVertical,
  DownloadSimple,
  Eye,
  EyeSlash,
  FilmReel,
  FolderSimple,
  FunnelSimple,
  GearSix,
  Globe,
  HardDrives,
  Heart,
  MapPin,
  House,
  IdentificationCard,
  Image,
  type Icon as PhosphorIcon,
  Info,
  List,
  ListMagnifyingGlass,
  SlidersHorizontal,
  SidebarSimple,
  LockSimple,
  LockSimpleOpen,
  Key,
  LinkSimple,
  LinkSimpleBreak,
  Desktop,
  Laptop,
  DeviceMobile,
  DeviceTablet,
  MagnifyingGlass,
  Minus,
  ArrowsInSimple,
  ArrowsOutSimple,
  Pause,
  PictureInPicture,
  Play,
  ProhibitInset,
  Pulse,
  PushPin,
  PushPinSimpleSlash,
  Plus,
  ShareNetwork,
  ShieldCheck,
  StackPlus,
  ShieldWarning,
  Tray,
  SignOut,
  SkipBack,
  SkipForward,
  Sparkle,
  Snowflake,
  Confetti,
  Ghost,
  PaintBrush,
  SpeakerHigh,
  SpeakerX,
  Stack,
  SquaresFour,
  Star,
  Subtitles,
  TelevisionSimple,
  Trash,
  UploadSimple,
  User,
  PencilSimple,
  UserCircle,
  Waveform,
  Warning,
  WarningCircle,
  WifiSlash,
  X,
  XCircle,
} from "@phosphor-icons/react";
import { forwardRef } from "react";
import type { IconProps as PhosphorIconProps, IconWeight } from "@phosphor-icons/react";

/** Semantic icon names. Add new names here, never ad-hoc glyphs in views. */
export type IconName =
  // Navigation
  | "home"
  | "forYou"
  | "watchlist"
  | "calendar"
  | "history"
  | "audiobook"
  | "movies"
  | "tv"
  | "liveTV"
  | "library"
  | "collection"
  | "search"
  | "filter"
  | "sort"
  | "settings"
  | "notifications"
  | "request"
  // Player transport
  | "player"
  | "play"
  | "restart"
  | "copy"
  | "timestamp"
  | "pause"
  | "stop"
  | "skipBack"
  | "skipForward"
  | "subtitles"
  | "audio"
  | "volumeHigh"
  | "volumeMuted"
  | "pictureInPicture"
  | "fullscreen"
  | "exitFullscreen"
  | "minimise"
  | "expand"
  | "retry"
  | "refresh"
  // Feedback / states
  | "star"
  | "check"
  | "watched"
  | "checkCircle"
  | "xCircle"
  | "warning"
  | "warningCircle"
  | "info"
  | "wifiSlash"
  | "unavailable"
  // Account / profile
  | "account"
  | "user"
  | "profile"
  | "lock"
  | "unlock"
  | "key"
  | "link"
  | "linkBreak"
  | "devices"
  | "mac"
  | "laptop"
  | "phone"
  | "tablet"
  | "eye"
  | "eyeSlash"
  | "signOut"
  | "switchProfile"
  // Misc
  | "grid"
  | "list"
  | "sparkle"
  | "snowflake"
  | "confetti"
  | "ghost"
  | "paintBrush"
  | "pencil"
  | "image"
  | "externalLink"
  | "shuffle"
  | "sidebar"
  | "mapPin"
  | "folder"
  | "finder"
  | "globe"
  | "servers"
  | "activity"
  | "shield"
  | "admin"
  | "plus"
  | "minus"
  | "pin"
  | "unpin"
  | "trash"
  | "share"
  | "download"
  | "heart"
  | "more"
  | "moreVertical"
  | "dragHandle"
  | "arrowUp"
  | "arrowDown"
  | "upload"
  | "crop"
  | "chevronLeft"
  | "chevronRight"
  | "chevronUp"
  | "chevronDown"
  | "close"
  // Library management (sidebar context menu)
  | "scanLibrary"
  | "refreshMetadata";

/**
 * The semantic name → Phosphor component map. The single source of truth for
 * which glyph each name draws, and the only place Phosphor is imported from.
 */
const FINDER_PATH =
  "M11.995 1H5a4 4 0 0 0 -4 4v14a4 4 0 0 0 4 4h8.566c-0.292 -1.067 -0.559 -2.412 -0.773 -3.78 -0.257 0.02 -0.52 0.03 -0.793 0.03 -3.882 0 -6.337 -2.153 -7.124 -3.334a0.75 0.75 0 0 1 1.248 -0.832c0.546 0.82 2.558 2.666 5.876 2.666 0.199 0 0.392 -0.007 0.58 -0.02a41.46 41.46 0 0 1 -0.314 -3.48H10a0.75 0.75 0 0 1 -0.75 -0.75c0 -4.425 1.767 -9.934 2.745 -12.5Zm3.133 22c-0.312 -1.022 -0.613 -2.478 -0.854 -4.015 2.538 -0.614 4.089 -2.149 4.802 -3.005a0.75 0.75 0 1 0 -1.152 -0.96 7.524 7.524 0 0 1 -3.862 2.471c-0.195 -1.53 -0.312 -2.982 -0.312 -3.991a0.75 0.75 0 0 0 -0.75 -0.75h-2.233c0.197 -4.37 2.01 -9.696 2.839 -11.75H19a4 4 0 0 1 4 4v14a4 4 0 0 1 -4 4h-3.872ZM6.5 6.75a0.75 0.75 0 0 1 0.75 0.75v2a0.75 0.75 0 0 1 -1.5 0v-2a0.75 0.75 0 0 1 0.75 -0.75Zm10.75 0.75a0.75 0.75 0 0 0 -1.5 0v2a0.75 0.75 0 0 0 1.5 0v-2Z";

const ICONS: Record<Exclude<IconName, "finder">, PhosphorIcon> = {
  home: House,
  forYou: Sparkle,
  watchlist: BookmarkSimple,
  calendar: CalendarBlank,
  history: ClockCounterClockwise,
  audiobook: Headphones,
  movies: FilmReel,
  tv: TelevisionSimple,
  liveTV: MonitorPlay,
  library: Stack,
  collection: StackPlus,
  search: MagnifyingGlass,
  filter: FunnelSimple,
  sort: ArrowsDownUp,
  settings: GearSix,
  notifications: Bell,
  request: Tray,

  player: SlidersHorizontal,
  play: Play,
  restart: ArrowCounterClockwise,
  copy: Copy,
  timestamp: Clock,
  pause: Pause,
  stop: X,
  skipBack: SkipBack,
  skipForward: SkipForward,
  subtitles: Subtitles,
  audio: Waveform,
  volumeHigh: SpeakerHigh,
  volumeMuted: SpeakerX,
  pictureInPicture: PictureInPicture,
  fullscreen: ArrowsOutSimple,
  exitFullscreen: ArrowsInSimple,
  minimise: CaretLeft,
  expand: CaretRight,
  retry: ArrowClockwise,
  refresh: ArrowClockwise,

  star: Star,
  shuffle: Shuffle,
  check: Check,
  watched: CheckCircle,
  checkCircle: CheckCircle,
  xCircle: XCircle,
  warning: Warning,
  warningCircle: WarningCircle,
  info: Info,
  wifiSlash: WifiSlash,
  unavailable: ProhibitInset,

  account: IdentificationCard,
  user: User,
  profile: UserCircle,
  lock: LockSimple,
  unlock: LockSimpleOpen,
  key: Key,
  link: LinkSimple,
  linkBreak: LinkSimpleBreak,
  devices: Devices,
  mac: Desktop,
  laptop: Laptop,
  phone: DeviceMobile,
  tablet: DeviceTablet,
  eye: Eye,
  eyeSlash: EyeSlash,
  signOut: SignOut,
  switchProfile: UserCircle,

  grid: SquaresFour,
  list: List,
  sparkle: Sparkle,
  snowflake: Snowflake,
  confetti: Confetti,
  ghost: Ghost,
  paintBrush: PaintBrush,
  pencil: PencilSimple,
  externalLink: ArrowSquareOut,
  sidebar: SidebarSimple,
  folder: FolderSimple,
  mapPin: MapPin,
  globe: Globe,
  servers: HardDrives,
  activity: Pulse,
  shield: ShieldCheck,
  admin: ShieldWarning,
  plus: Plus,
  minus: Minus,
  pin: PushPin,
  unpin: PushPinSimpleSlash,
  trash: Trash,
  share: ShareNetwork,
  download: DownloadSimple,
  heart: Heart,
  more: DotsThree,
  moreVertical: DotsThreeVertical,
  dragHandle: DotsSixVertical,
  image: Image,
  arrowUp: ArrowUp,
  arrowDown: ArrowDown,
  upload: UploadSimple,
  crop: Crop,
  chevronLeft: CaretLeft,
  chevronRight: CaretRight,
  chevronUp: CaretUp,
  chevronDown: CaretDown,
  close: X,
  // Library management: a list/folder being scanned, and the circular arrow
  // for refreshing metadata (the same glyph as `refresh`).
  scanLibrary: ListMagnifyingGlass,
  refreshMetadata: ArrowClockwise,
};

export interface IconProps {
  name: IconName;
  /** Icon size in px (or any SVG length). Default 20. */
  size?: string | number;
  /** Stroke/weight variant. Default "regular" (outlined). */
  weight?: IconWeight;
  color?: string;
  className?: string;
  /** Accessible label, rendered as the SVG `aria-label`/`alt`. */
  label?: string;
}

/**
 * Renders a Phosphor icon by semantic name. Focused and strongly typed: the
 * `name` union is the only way in.
 */
export const Icon = forwardRef<SVGSVGElement, IconProps>(function Icon(
  { name, size = 20, weight = "regular", color = "currentColor", className, label },
  ref,
) {
  const aria: Pick<PhosphorIconProps, "aria-label" | "role" | "alt" | "aria-hidden"> = label
    ? { "aria-label": label, role: "img", alt: label }
    : { "aria-hidden": true };
  if (name === "finder") {
    return (
      <svg
        ref={ref}
        xmlns="http://www.w3.org/2000/svg"
        viewBox="0 0 24 24"
        width={size}
        height={size}
        className={className}
        fill={color}
        {...aria}
      >
        <path fillRule="evenodd" clipRule="evenodd" d={FINDER_PATH} />
      </svg>
    );
  }
  const Component = ICONS[name];
  return (
    <Component
      ref={ref}
      size={size}
      weight={name === "watched" ? "fill" : weight}
      color={name === "watched" ? "var(--success)" : color}
      className={className}
      {...aria}
    />
  );
});

export default Icon;
