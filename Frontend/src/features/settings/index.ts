// Settings feature: the full-screen Settings sheet with its own fixed dark
// sidebar (account details, connected Silo server, and the acting profile's
// effective settings read from the server's settings manifest and written
// back automatically, plus audio and subtitle placeholders). The server
// administration panel still opens in the browser via `system.openAdmin`.
export {
  SettingsOverlay,
  SettingsPanel,
  applyValueToState,
  settingsSections,
  languageName,
  groupedSections,
} from "./SettingsOverlay";
export { SettingsProfileCard } from "./SettingsProfileCard";
export type { ProfileActionHandlers, ProfileLibraryOption } from "./SettingsProfileCard";
export { SettingsProfileRestrictions } from "./SettingsProfileRestrictions";
export { ProfilePhotoCropDialog, loadImageFile } from "./ProfilePhotoCropDialog";
export {
  PROFILE_PHOTO_CROP_OUTPUT_SIZE,
  PROFILE_PHOTO_MAX_ZOOM,
  PROFILE_PHOTO_MIN_ZOOM,
  clampCropState,
  coverScale,
  cropMetrics,
  frameRect,
  panBy,
  validateProfilePhotoFile,
  zoomAtPoint,
  zoomTo,
} from "./profilePhotoCrop";
