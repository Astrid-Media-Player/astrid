// The one place every icon in the app comes from.
//
// Astrid uses Phosphor Icons (`@phosphor-icons/react`, MIT) — see
// THIRD_PARTY_NOTICES. No other icon family, no Lucide/Heroicons, and no
// Unicode/emoji glyphs. A screen never imports a Phosphor icon directly: it
// imports `<Icon name="…" />`, so the family and stroke weight stay consistent
// and can be swapped in one file.
import {
  ArrowClockwise,
  ArrowDown,
  ArrowUp,
  BookmarkSimple,
  CalendarBlank,
  CaretDown,
  CaretLeft,
  CaretRight,
  CaretUp,
  Check,
  CheckCircle,
  ClockCounterClockwise,
  Crop,
  DotsSixVertical,
  DotsThree,
  ArrowSquareOut,
  DotsThreeVertical,
  DownloadSimple,
  Eye,
  EyeSlash,
  FilmReel,
  FolderSimple,
  GearSix,
  Globe,
  HardDrives,
  Heart,
  MapPin,
  House,
  Image,
  type Icon as PhosphorIcon,
  Info,
  List,
  ListMagnifyingGlass,
  SidebarSimple,
  LockSimple,
  Key,
  LinkSimple,
  LinkSimpleBreak,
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
  Pulse,
  PushPin,
  PushPinSimpleSlash,
  Plus,
  ShareNetwork,
  ShieldCheck,
  StackPlus,
  ShieldWarning,
  SignOut,
  SkipBack,
  SkipForward,
  Sparkle,
  PaintBrush,
  SpeakerHigh,
  SpeakerX,
  SpinnerGap,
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
  | "movies"
  | "tv"
  | "library"
  | "collection"
  | "search"
  | "settings"
  // Player transport
  | "play"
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
  | "spinner"
  | "wifiSlash"
  // Account / profile
  | "user"
  | "profile"
  | "lock"
  | "key"
  | "link"
  | "linkBreak"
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
  | "paintBrush"
  | "pencil"
  | "image"
  | "externalLink"
  | "sidebar"
  | "mapPin"
  | "folder"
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
const ICONS: Record<IconName, PhosphorIcon> = {
  home: House,
  forYou: Sparkle,
  watchlist: BookmarkSimple,
  calendar: CalendarBlank,
  history: ClockCounterClockwise,
  movies: FilmReel,
  tv: TelevisionSimple,
  library: Stack,
  collection: StackPlus,
  search: MagnifyingGlass,
  settings: GearSix,

  play: Play,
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
  check: Check,
  watched: CheckCircle,
  checkCircle: CheckCircle,
  xCircle: XCircle,
  warning: Warning,
  warningCircle: WarningCircle,
  info: Info,
  spinner: SpinnerGap,
  wifiSlash: WifiSlash,

  user: User,
  profile: UserCircle,
  lock: LockSimple,
  key: Key,
  link: LinkSimple,
  linkBreak: LinkSimpleBreak,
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
  const Component = ICONS[name];
  const aria: Pick<PhosphorIconProps, "aria-label" | "role" | "alt" | "aria-hidden"> = label
    ? { "aria-label": label, role: "img", alt: label }
    : { "aria-hidden": true };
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
