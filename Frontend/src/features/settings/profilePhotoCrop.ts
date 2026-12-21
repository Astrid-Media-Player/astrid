// Geometry for the profile photo crop dialog: mapping a square crop frame over
// an image at a pan offset and zoom factor, normalising the output crop, and
// checking an uploaded photo before it is decoded.
//
// All values are in source-image pixels unless a name says otherwise. The
// crop frame is always square, sized `outputSize` (in frame units), and the
// image is scaled so its shorter side covers the frame at `zoom === 1`.

export const PROFILE_PHOTO_CROP_OUTPUT_SIZE = 512;
export const PROFILE_PHOTO_MIN_ZOOM = 1;
export const PROFILE_PHOTO_MAX_ZOOM = 3;
/** The photo types the profile photo upload route accepts (JPEG, PNG, WebP). */
export const PROFILE_PHOTO_UPLOAD_TYPES = ["image/jpeg", "image/png", "image/webp"] as const;
/** The upload route's own limit: the photo is JPEG, PNG or WebP, at most 10 MiB. */
export const PROFILE_PHOTO_MAX_UPLOAD_BYTES = 10 * 1024 * 1024;

export interface CropState {
  /** Zoom from `PROFILE_PHOTO_MIN_ZOOM` to `PROFILE_PHOTO_MAX_ZOOM`. */
  zoom: number;
  /** Pan offset in frame pixels (screen space of the crop viewport). */
  offsetX: number;
  offsetY: number;
}

export interface CropMetrics {
  /** Scale from source pixels to frame pixels (the "cover" scale times zoom). */
  scale: number;
  /** The source rectangle the crop frame shows. */
  sourceX: number;
  sourceY: number;
  sourceSize: number;
  /** How far the pan offsets may go on each axis, in frame pixels (>= 0). */
  maxOffsetX: number;
  maxOffsetY: number;
}

/** The scale at which an image covers a square frame exactly (no empty corners). */
export function coverScale(imageWidth: number, imageHeight: number, frameSize: number): number {
  const w = Math.max(1, imageWidth);
  const h = Math.max(1, imageHeight);
  return Math.max(frameSize / w, frameSize / h);
}

/** Clamps a zoom to the allowed range. */
export function clampZoom(zoom: number): number {
  if (!Number.isFinite(zoom)) return PROFILE_PHOTO_MIN_ZOOM;
  return Math.min(PROFILE_PHOTO_MAX_ZOOM, Math.max(PROFILE_PHOTO_MIN_ZOOM, zoom));
}

/** Clamps a pan offset so the scaled image always covers the frame. */
export function clampCropState(
  state: CropState,
  imageWidth: number,
  imageHeight: number,
  frameSize: number,
): CropState {
  const zoom = clampZoom(state.zoom);
  const scale = coverScale(imageWidth, imageHeight, frameSize) * zoom;
  const scaledWidth = imageWidth * scale;
  const scaledHeight = imageHeight * scale;
  const maxOffsetX = Math.max(0, (scaledWidth - frameSize) / 2);
  const maxOffsetY = Math.max(0, (scaledHeight - frameSize) / 2);
  return {
    zoom,
    offsetX: Math.min(maxOffsetX, Math.max(-maxOffsetX, state.offsetX)),
    offsetY: Math.min(maxOffsetY, Math.max(-maxOffsetY, state.offsetY)),
  };
}

/** Where the source image sits inside the frame: the drawn rectangle. */
export function frameRect(
  state: CropState,
  imageWidth: number,
  imageHeight: number,
  frameSize: number,
): { x: number; y: number; width: number; height: number } {
  const clamped = clampCropState(state, imageWidth, imageHeight, frameSize);
  const scale = coverScale(imageWidth, imageHeight, frameSize) * clamped.zoom;
  const width = imageWidth * scale;
  const height = imageHeight * scale;
  return {
    x: (frameSize - width) / 2 + clamped.offsetX,
    y: (frameSize - height) / 2 + clamped.offsetY,
    width,
    height,
  };
}

/** The source-pixel rectangle the crop frame shows, for drawing onto a canvas. */
export function cropMetrics(
  state: CropState,
  imageWidth: number,
  imageHeight: number,
  frameSize: number,
): CropMetrics {
  const clamped = clampCropState(state, imageWidth, imageHeight, frameSize);
  const scale = coverScale(imageWidth, imageHeight, frameSize) * clamped.zoom;
  const sourceSize = frameSize / scale;
  const drawn = frameRect(clamped, imageWidth, imageHeight, frameSize);
  return {
    scale,
    sourceX: -drawn.x / scale,
    sourceY: -drawn.y / scale,
    sourceSize,
    maxOffsetX: Math.max(0, (imageWidth * scale - frameSize) / 2),
    maxOffsetY: Math.max(0, (imageHeight * scale - frameSize) / 2),
  };
}

/** Zooms around the centre of the frame without moving the picture out of bounds. */
export function zoomTo(
  state: CropState,
  zoom: number,
  imageWidth: number,
  imageHeight: number,
  frameSize: number,
): CropState {
  return clampCropState({ ...state, zoom: clampZoom(zoom) }, imageWidth, imageHeight, frameSize);
}

/** Moves the pan offset by a delta in frame pixels, clamped to the bounds. */
export function panBy(
  state: CropState,
  dx: number,
  dy: number,
  imageWidth: number,
  imageHeight: number,
  frameSize: number,
): CropState {
  return clampCropState(
    { ...state, offsetX: state.offsetX + dx, offsetY: state.offsetY + dy },
    imageWidth,
    imageHeight,
    frameSize,
  );
}

/** Zooms around a point in the frame (pointer position), keeping that point over
 * the same part of the picture and clamping to the bounds. */
export function zoomAtPoint(
  state: CropState,
  zoom: number,
  pointX: number,
  pointY: number,
  imageWidth: number,
  imageHeight: number,
  frameSize: number,
): CropState {
  const nextZoom = clampZoom(zoom);
  const before = frameRect(state, imageWidth, imageHeight, frameSize);
  const ratio = before.width > 0 ? (before.width * nextZoom) / (before.width * state.zoom) : 1;
  const scale = ratio;
  const center = frameSize / 2;
  // Keep the source under the pointer fixed while the scale changes.
  const offsetX = pointX - center - ((pointX - center) * scale) + state.offsetX * scale;
  const offsetY = pointY - center - ((pointY - center) * scale) + state.offsetY * scale;
  return clampCropState({ zoom: nextZoom, offsetX, offsetY }, imageWidth, imageHeight, frameSize);
}

/** Whether a picked file is an acceptable profile photo, and why not if so. */
export function validateProfilePhotoFile(
  file: Pick<File, "name" | "size" | "type">,
): { ok: true } | { ok: false; reason: "type" | "size" } {
  const type = (file.type || "").toLowerCase();
  if (type && !(PROFILE_PHOTO_UPLOAD_TYPES as readonly string[]).includes(type)) {
    return { ok: false, reason: "type" };
  }
  if (file.size > PROFILE_PHOTO_MAX_UPLOAD_BYTES) {
    return { ok: false, reason: "size" };
  }
  return { ok: true };
}

/**
 * Draws the cropped square onto a canvas and encodes it as a JPEG file,
 * ready for the profile photo upload command. The output is always
 * `size × size` pixels (512 by default) so the server stores a clean portrait
 * rather than re-cropping the original's centre.
 */
export function renderProfilePhotoCrop(
  image: CanvasImageSource & { width?: number; height?: number },
  imageWidth: number,
  imageHeight: number,
  state: CropState,
  frameSize: number,
  size: number = PROFILE_PHOTO_CROP_OUTPUT_SIZE,
  quality = 0.92,
): Promise<File> {
  const metrics = cropMetrics(state, imageWidth, imageHeight, frameSize);
  const canvas = document.createElement("canvas");
  canvas.width = size;
  canvas.height = size;
  const context = canvas.getContext("2d");
  if (!context) {
    return Promise.reject(new Error("Canvas is not available"));
  }
  // Fill white first: a transparent PNG would otherwise turn black in JPEG.
  context.fillStyle = "#ffffff";
  context.fillRect(0, 0, size, size);
  context.imageSmoothingEnabled = true;
  context.imageSmoothingQuality = "high";
  context.drawImage(
    image,
    metrics.sourceX,
    metrics.sourceY,
    metrics.sourceSize,
    metrics.sourceSize,
    0,
    0,
    size,
    size,
  );
  return new Promise((resolve, reject) => {
    canvas.toBlob(
      (blob) => {
        if (!blob) {
          reject(new Error("Could not encode the cropped photo"));
          return;
        }
        resolve(new File([blob], "profile-photo.jpg", { type: "image/jpeg" }));
      },
      "image/jpeg",
      quality,
    );
  });
}
