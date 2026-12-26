// The profile photo crop dialog: shown after a photo is chosen from disk,
// before it is uploaded. The photo is panned by dragging and zoomed with the
// slider, the mouse wheel or the keyboard; the square frame becomes the round
// profile photo on the server. "Use photo" rasterises the frame to a 512×512
// JPEG and hands the file to the caller; Cancel/backdrop/Escape close without
// upload.
import { Button } from "../../components/common/Button";
import { Slider } from "../../components/forms/Slider";
import { Tooltip } from "../../components/common/Tooltip";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";
import {
  PROFILE_PHOTO_CROP_OUTPUT_SIZE,
  PROFILE_PHOTO_MAX_ZOOM,
  PROFILE_PHOTO_MIN_ZOOM,
  clampCropState,
  clampZoom,
  frameRect,
  panBy,
  renderProfilePhotoCrop,
  zoomAtPoint,
  zoomTo,
  type CropState,
} from "./profilePhotoCrop";

const FRAME_SIZE = 288;
const PREVIEW_SIZE = 64;
const CLOSE_ANIMATION_MS = 180;

export interface LoadedImage {
  element: HTMLImageElement;
  /** The image URL (`data:` — the page CSP allows `data:` images, not `blob:`). */
  src: string;
  width: number;
  height: number;
}

/** Decodes an image file into an `HTMLImageElement` and its natural size.
 *
 * The file is read as a `data:` URL rather than a `blob:` object URL: the
 * bundled page's Content Security Policy allows `img-src 'self' data: http:
 * https:` and would refuse to load a `blob:` image. */
export function loadImageFile(file: File): Promise<LoadedImage> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(new Error("The picture could not be read"));
    reader.onload = () => {
      const src = typeof reader.result === "string" ? reader.result : "";
      if (!src) {
        reject(new Error("The picture could not be read"));
        return;
      }
      const image = new Image();
      image.onload = () => {
        const width = image.naturalWidth || image.width;
        const height = image.naturalHeight || image.height;
        if (!width || !height) {
          reject(new Error("The picture has no dimensions"));
          return;
        }
        resolve({ element: image, src, width, height });
      };
      image.onerror = () => reject(new Error("The picture could not be read"));
      image.src = src;
    };
    reader.readAsDataURL(file);
  });
}

export function ProfilePhotoCropDialog({
  image,
  busy = false,
  error: controlledError,
  onCancel,
  onConfirm,
  onError,
}: {
  image: LoadedImage;
  /** While the upload runs, both buttons disable and the dialog stays open. */
  busy?: boolean;
  /** A message shown inside the dialog (for example, an upload refusal). */
  error?: string;
  onCancel: () => void;
  /** Hands the cropped JPEG over; the caller closes the dialog on success. */
  onConfirm: (file: File) => void;
  onError?: (message: string) => void;
}) {
  const [open, setOpen] = useState(false);
  const [closing, setClosing] = useState(false);
  const [crop, setCrop] = useState<CropState>({
    zoom: PROFILE_PHOTO_MIN_ZOOM,
    offsetX: 0,
    offsetY: 0,
  });
  const [dragging, setDragging] = useState(false);
  const [localError, setLocalError] = useState<string | undefined>(undefined);
  const [rendering, setRendering] = useState(false);
  const closeTimer = useRef<number | undefined>(undefined);
  const drag = useRef<{ pointerId: number; x: number; y: number; origin: CropState } | undefined>(
    undefined,
  );
  const stage = useRef<HTMLDivElement>(null);
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);

  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setOpen(true));
    return () => window.cancelAnimationFrame(frame);
  }, []);

  useEffect(
    () => () => {
      if (closeTimer.current !== undefined) window.clearTimeout(closeTimer.current);
    },
    [],
  );

  useEffect(() => {
    setLocalError(undefined);
  }, [controlledError]);

  const error = localError ?? controlledError;

  const requestClose = useCallback(
    (action: () => void) => {
      if (busy || rendering || closing || closeTimer.current !== undefined) return;
      setClosing(true);
      closeTimer.current = window.setTimeout(() => {
        closeTimer.current = undefined;
        action();
      }, CLOSE_ANIMATION_MS);
    },
    [busy, closing, rendering],
  );

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (isSearchableSelectTarget(event.target)) return;
      if (event.key === "Escape") {
        event.stopPropagation();
        requestClose(onCancel);
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [onCancel, requestClose]);

  const update = useCallback(
    (next: CropState) => setCrop(clampCropState(next, image.width, image.height, FRAME_SIZE)),
    [image.height, image.width],
  );

  const rect = useMemo(
    () => frameRect(crop, image.width, image.height, FRAME_SIZE),
    [crop, image.height, image.width],
  );

  const onPointerDown = (event: React.PointerEvent<HTMLDivElement>) => {
    if (busy || rendering || event.button !== 0) return;
    event.currentTarget.setPointerCapture?.(event.pointerId);
    drag.current = { pointerId: event.pointerId, x: event.clientX, y: event.clientY, origin: crop };
    setDragging(true);
  };
  const onPointerMove = (event: React.PointerEvent<HTMLDivElement>) => {
    const active = drag.current;
    if (!active || active.pointerId !== event.pointerId) return;
    update(
      panBy(
        active.origin,
        event.clientX - active.x,
        event.clientY - active.y,
        image.width,
        image.height,
        FRAME_SIZE,
      ),
    );
  };
  const endDrag = (event: React.PointerEvent<HTMLDivElement>) => {
    if (drag.current?.pointerId !== event.pointerId) return;
    drag.current = undefined;
    setDragging(false);
  };

  // Wheel zoom over the stage: Ctrl/⌘ or a plain wheel both zoom; the native
  // page scroll is suppressed so the wheel never scrolls the Settings sheet.
  useEffect(() => {
    const element = stage.current;
    if (!element) return;
    const onWheel = (event: WheelEvent) => {
      if (busy || rendering) return;
      event.preventDefault();
      const bounds = element.getBoundingClientRect();
      const pointX = event.clientX - bounds.left;
      const pointY = event.clientY - bounds.top;
      const factor = event.deltaY < 0 ? 1.08 : 1 / 1.08;
      setCrop((current) =>
        zoomAtPoint(
          current,
          current.zoom * factor,
          pointX,
          pointY,
          image.width,
          image.height,
          FRAME_SIZE,
        ),
      );
    };
    element.addEventListener("wheel", onWheel, { passive: false });
    return () => element.removeEventListener("wheel", onWheel);
  }, [busy, rendering, image.height, image.width]);

  const onKeyDown = (event: React.KeyboardEvent) => {
    const step = event.shiftKey ? 16 : 4;
    const isSlider = (event.target as HTMLElement | null)?.classList.contains(
      "astrid-crop__slider",
    );
    if (
      event.key === "ArrowLeft" ||
      event.key === "ArrowRight" ||
      event.key === "ArrowUp" ||
      event.key === "ArrowDown"
    ) {
      if (isSlider) return; // the range input handles arrows itself
      event.preventDefault();
      event.stopPropagation();
      const dx = event.key === "ArrowLeft" ? -step : event.key === "ArrowRight" ? step : 0;
      const dy = event.key === "ArrowUp" ? -step : event.key === "ArrowDown" ? step : 0;
      setCrop((current) => panBy(current, dx, dy, image.width, image.height, FRAME_SIZE));
    } else if (event.key === "+" || event.key === "=") {
      event.preventDefault();
      setCrop((current) =>
        zoomTo(current, current.zoom + 0.1, image.width, image.height, FRAME_SIZE),
      );
    } else if (event.key === "-" || event.key === "_") {
      event.preventDefault();
      setCrop((current) =>
        zoomTo(current, current.zoom - 0.1, image.width, image.height, FRAME_SIZE),
      );
    } else if (event.key === "Enter") {
      event.preventDefault();
      void confirm();
    }
  };

  const confirm = async () => {
    if (busy || rendering) return;
    setRendering(true);
    setLocalError(undefined);
    try {
      const file = await renderProfilePhotoCrop(
        image.element,
        image.width,
        image.height,
        crop,
        FRAME_SIZE,
        PROFILE_PHOTO_CROP_OUTPUT_SIZE,
      );
      onConfirm(file);
    } catch (cause) {
      const message =
        cause instanceof Error
          ? cause.message
          : t("That photo could not be prepared. Please try another one.");
      setLocalError(t("That photo could not be prepared. Please try another one."));
      onError?.(message);
    } finally {
      setRendering(false);
    }
  };

  const disabled = busy || rendering;
  const content = (
    <div
      className="astrid-dialog-backdrop astrid-crop-backdrop"
      role="presentation"
      data-open={open && !closing ? true : undefined}
      data-closing={closing || undefined}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) requestClose(onCancel);
      }}
    >
      <div
        ref={dialogRef}
        className="astrid-dialog astrid-crop"
        role="dialog"
        aria-modal="true"
        aria-label={t("Crop profile photo")}
        onKeyDown={onKeyDown}
        tabIndex={-1}
      >
        <header className="astrid-crop__head">
          <span className="astrid-crop__icon" aria-hidden="true">
            <Icon name="crop" size={18} />
          </span>
          <div className="astrid-crop__titles">
            <h2 className="astrid-crop__title">{t("Crop profile photo")}</h2>
            <p className="astrid-crop__hint">
              {t("Drag to reposition and zoom to frame the photo.")}
            </p>
          </div>
        </header>

        <div className="astrid-crop__body">
          <div
            ref={stage}
            className="astrid-crop__stage"
            data-dragging={dragging || undefined}
            style={{ width: FRAME_SIZE, height: FRAME_SIZE }}
            onPointerDown={onPointerDown}
            onPointerMove={onPointerMove}
            onPointerUp={endDrag}
            onPointerCancel={endDrag}
            role="img"
            aria-label={t("Drag to move the photo; scroll or use the slider to zoom")}
          >
            <img
              className="astrid-crop__image"
              src={image.src}
              alt=""
              draggable={false}
              style={{
                width: rect.width,
                height: rect.height,
                transform: `translate(${rect.x}px, ${rect.y}px)`,
              }}
            />
            <span className="astrid-crop__grid" aria-hidden="true" />
            <span className="astrid-crop__ring" aria-hidden="true" />
          </div>

          <div className="astrid-crop__preview" aria-hidden="true">
            <div className="astrid-crop__preview-window">
              <img
                className="astrid-crop__preview-image"
                src={image.src}
                alt=""
                draggable={false}
                style={{
                  width: (rect.width / FRAME_SIZE) * PREVIEW_SIZE,
                  height: (rect.height / FRAME_SIZE) * PREVIEW_SIZE,
                  transform: `translate(${(rect.x / FRAME_SIZE) * PREVIEW_SIZE}px, ${(rect.y / FRAME_SIZE) * PREVIEW_SIZE}px)`,
                }}
              />
            </div>
            <span className="astrid-crop__preview-label">{t("Preview")}</span>
          </div>
        </div>

        <div className="astrid-crop__controls">
          <Tooltip label={t("Zoom out")}>
            <button
              type="button"
              className="astrid-icon-button astrid-crop__zoom-button"
              aria-label={t("Zoom out")}
              disabled={disabled || crop.zoom <= PROFILE_PHOTO_MIN_ZOOM}
              onClick={() =>
                setCrop((current) =>
                  zoomTo(
                    current,
                    clampZoom(current.zoom - 0.1),
                    image.width,
                    image.height,
                    FRAME_SIZE,
                  ),
                )
              }
            >
              <Icon name="minus" size={14} />
            </button>
          </Tooltip>
          <Slider
            className="astrid-crop__slider"
            aria-label={t("Zoom")}
            min={PROFILE_PHOTO_MIN_ZOOM}
            max={PROFILE_PHOTO_MAX_ZOOM}
            step={0.01}
            value={crop.zoom}
            disabled={disabled}
            onChange={(event) =>
              setCrop((current) =>
                zoomTo(current, Number(event.target.value), image.width, image.height, FRAME_SIZE),
              )
            }
          />
          <Tooltip label={t("Zoom in")}>
            <button
              type="button"
              className="astrid-icon-button astrid-crop__zoom-button"
              aria-label={t("Zoom in")}
              disabled={disabled || crop.zoom >= PROFILE_PHOTO_MAX_ZOOM}
              onClick={() =>
                setCrop((current) =>
                  zoomTo(
                    current,
                    clampZoom(current.zoom + 0.1),
                    image.width,
                    image.height,
                    FRAME_SIZE,
                  ),
                )
              }
            >
              <Icon name="plus" size={14} />
            </button>
          </Tooltip>
          <Button
            type="button"
            className="astrid-crop__reset"
            size="sm"
            variant="subtle"
            disabled={
              disabled ||
              (crop.zoom === PROFILE_PHOTO_MIN_ZOOM && crop.offsetX === 0 && crop.offsetY === 0)
            }
            onClick={() => setCrop({ zoom: PROFILE_PHOTO_MIN_ZOOM, offsetX: 0, offsetY: 0 })}
          >
            {t("Reset")}
          </Button>
        </div>

        {error ? (
          <div className="astrid-crop__error" role="alert">
            <Icon name="warningCircle" size={14} />
            <span>{error}</span>
          </div>
        ) : null}

        <div className="astrid-crop__actions">
          <Button
            type="button"
            className="astrid-crop__button"
            disabled={disabled}
            onClick={() => requestClose(onCancel)}
          >
            {t("Cancel")}
          </Button>
          <Button
            type="button"
            className="astrid-crop__button"
            variant="primary"
            disabled={disabled}
            autoFocus
            onClick={() => void confirm()}
          >
            {busy || rendering ? t("Saving…") : t("Use photo")}
          </Button>
        </div>
      </div>
    </div>
  );

  if (typeof document === "undefined" || !document.body) return content;
  return createPortal(content, document.body);
}
