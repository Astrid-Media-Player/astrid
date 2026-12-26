// The metadata editor's Images tab: choose the poster, backdrop, logo (or an
// episode's still) from the providers and local artwork the server offers, or
// upload a local image. Selections apply immediately on the server — not by
// the dialog's Save button — like Silo's image picker.
import { Button } from "../../components/common/Button";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useRef, useState } from "react";
import type { ChangeEvent } from "react";
import { Commands } from "../../bridge/types";
import type { ItemImagePayload, MetadataEditState } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { Icon } from "../../components/common/Icon";
import { t } from "../../i18n";
import { StateView } from "../../components/common/StateView";

const UPLOAD_TYPES = ["image/jpeg", "image/png", "image/webp"];
const MAX_UPLOAD_BYTES = 10 * 1024 * 1024;

const SLOT_LABELS: Record<string, { label: string; upload: string; apply: string }> = {
  poster: {
    label: "Posters",
    upload: "Upload poster",
    apply: "Apply Poster",
  },
  backdrop: {
    label: "Backdrops",
    upload: "Upload backdrop",
    apply: "Apply Backdrop",
  },
  logo: {
    label: "Logos",
    upload: "Upload logo",
    apply: "Apply Logo",
  },
  still: {
    label: "Stills",
    upload: "Upload still",
    apply: "Apply Still",
  },
};

export function ImagesTab({
  state,
  setState,
  adopt,
  reading,
  reload,
}: {
  state: MetadataEditState;
  /** Local optimistic patch (e.g. the applying flag) while a call is in flight. */
  setState: (update: (current: MetadataEditState | null) => MetadataEditState | null) => void;
  adopt: (next: MetadataEditState) => void;
  /** The image choices are being read. */
  reading: boolean;
  reload: () => void;
}) {
  const bridge = useBridge();
  const images = state.images;
  const slot = images.slot || images.slots[0] || "poster";
  const slotLabels = SLOT_LABELS[slot] ?? SLOT_LABELS.poster!;
  const fileInput = useRef<HTMLInputElement>(null);
  const [localError, setLocalError] = useState<string | undefined>(undefined);
  const pending = images.isApplying;
  // Both buttons disable while either runs; only the one pressed shows progress.
  const [action, setAction] = useState<"apply" | "upload" | undefined>(undefined);
  const applying = pending && action === "apply";
  const uploading = pending && action === "upload";
  // An empty list means "no artwork" only once the server has answered.
  const awaitingChoices =
    images.choices.length === 0 &&
    (reading || images.loading === "idle" || images.loading === "loading");

  // Native sends the metadata state back; bridge failures arrive as typed
  // errors. Either way the person sees what is going on and why it failed.
  const call = (
    command: typeof Commands.metadataImagesFilter | typeof Commands.metadataImageSlot,
    payload: Record<string, unknown>,
  ) => {
    void bridge
      .send<MetadataEditState>(command, { itemID: state.itemID, ...payload })
      .then(adopt)
      .catch((error: unknown) => {
        const message =
          error && typeof error === "object" && "message" in error
            ? String((error as { message: unknown }).message)
            : t("The metadata request failed.");
        setState((current) =>
          current ? { ...current, images: { ...current.images, error: message } } : current,
        );
      });
  };

  const setApplying = (applying: boolean) => {
    setState((current) =>
      current
        ? { ...current, images: { ...current.images, isApplying: applying, error: undefined } }
        : current,
    );
  };

  const selectSlot = (next: string) => {
    if (next === slot) return;
    call(Commands.metadataImageSlot, { slot: next });
  };
  const selectChoice = (choice: ItemImagePayload | null) => {
    call(Commands.metadataImageSlot, {
      slot,
      selectedURL: choice ? choice.originalURL : "",
    });
  };
  const apply = () => {
    const current = images.choices.find((choice) => choice.originalURL === images.selectedURL);
    if (!current || pending) return;
    setLocalError(undefined);
    setAction("apply");
    setApplying(true);
    void bridge
      .send<MetadataEditState>(Commands.metadataImagesApply, {
        itemID: state.itemID,
        originalURL: current.originalURL,
        type: current.type || slot,
        providerID: current.providerID,
      })
      .then(adopt)
      .catch((error: unknown) => {
        const message =
          error && typeof error === "object" && "message" in error
            ? String((error as { message: unknown }).message)
            : t("The metadata request failed.");
        setState((current) =>
          current
            ? {
                ...current,
                images: {
                  ...current.images,
                  isApplying: false,
                  error: message,
                },
              }
            : current,
        );
      });
  };
  const upload = (event: ChangeEvent<HTMLInputElement>) => {
    const file = event.target.files?.[0];
    event.target.value = "";
    if (!file || pending) return;
    // Some files reach the page with an empty or generic MIME type: fall back
    // to the extension so a valid PNG/JPEG/WebP is still accepted.
    const declaredType = file.type && file.type !== "application/octet-stream" ? file.type : "";
    const extension = file.name.toLowerCase().split(".").pop() ?? "";
    const contentType =
      declaredType ||
      (extension === "png"
        ? "image/png"
        : extension === "jpg" || extension === "jpeg"
          ? "image/jpeg"
          : extension === "webp"
            ? "image/webp"
            : "");
    if (!UPLOAD_TYPES.includes(contentType)) {
      setLocalError(t("Choose a JPEG, PNG or WebP image"));
      return;
    }
    if (file.size > MAX_UPLOAD_BYTES) {
      setLocalError(t("Images can be at most 10 MiB. Please try another image."));
      return;
    }
    setLocalError(undefined);
    setAction("upload");
    setApplying(true);
    const reader = new FileReader();
    reader.onload = () => {
      const result = typeof reader.result === "string" ? reader.result : "";
      const comma = result.indexOf(",");
      const data = comma >= 0 ? result.slice(comma + 1) : result;
      void bridge
        .send<MetadataEditState>(Commands.metadataImagesUpload, {
          itemID: state.itemID,
          type: slot,
          data,
          filename: file.name || "image.png",
          contentType,
        })
        .then(adopt)
        .catch((error: unknown) => {
          const message =
            error && typeof error === "object" && "message" in error
              ? String((error as { message: unknown }).message)
              : t("The metadata request failed.");
          setState((current) =>
            current
              ? {
                  ...current,
                  images: {
                    ...current.images,
                    isApplying: false,
                    error: message,
                  },
                }
              : current,
          );
        });
    };
    reader.onerror = () => {
      setApplying(false);
      setLocalError(t("The metadata request failed."));
    };
    reader.readAsDataURL(file);
  };

  const providerErrors = Object.entries(images.providerErrors ?? {});
  const selected =
    images.choices.find((choice) => choice.originalURL === images.selectedURL) ?? null;
  const currentURL = images.appliedURL ?? currentReference(images, slot);

  return (
    <div className="astrid-metadata-images">
      <p className="astrid-metadata-match__hint">{t("Image changes apply immediately.")}</p>

      <div className="astrid-metadata-images__toolbar">
        <div className="astrid-metadata-images__slots" role="tablist" aria-label={t("Image types")}>
          {images.slots.map((item) => (
            <button
              key={item}
              type="button"
              role="tab"
              aria-selected={item === slot}
              className="astrid-metadata-images__slot"
              onClick={() => selectSlot(item)}
            >
              {t((SLOT_LABELS[item] ?? SLOT_LABELS.poster!).label)}
            </button>
          ))}
        </div>
        <div className="astrid-metadata-images__actions">
          {slot !== "logo" && slot !== "still" ? (
            <button
              type="button"
              className="astrid-metadata-images__filter"
              aria-pressed={images.textlessOnly}
              onClick={() =>
                call(Commands.metadataImagesFilter, { textless: !images.textlessOnly })
              }
            >
              {t("Textless")}
            </button>
          ) : null}
          <Button
            type="button"
            size="sm"
            aria-busy={uploading || undefined}
            disabled={pending}
            onClick={() => fileInput.current?.click()}
          >
            <Icon
              name={uploading ? "spinner" : "upload"}
              size={13}
              className={uploading ? "astrid-spin" : undefined}
            />
            {t("Upload")}
          </Button>
          <input
            ref={fileInput}
            type="file"
            accept={UPLOAD_TYPES.join(",")}
            hidden
            onChange={upload}
          />
          {selected ? (
            <Button
              type="button"
              size="sm"
              variant="primary"
              aria-busy={applying || undefined}
              disabled={pending}
              onClick={apply}
            >
              {applying ? <Icon name="spinner" size={13} className="astrid-spin" /> : null}
              {applying ? t("Applying…") : t(slotLabels.apply)}
            </Button>
          ) : null}
        </div>
      </div>

      {images.providers.length > 1 ? (
        <div
          className="astrid-metadata-images__providers"
          role="group"
          aria-label={t("Filter by provider")}
        >
          <button
            type="button"
            className="astrid-metadata-images__chip"
            aria-pressed={images.providerFilter === undefined}
            onClick={() =>
              call(Commands.metadataImagesFilter, { provider: "", textless: images.textlessOnly })
            }
          >
            {t("All")}
          </button>
          {images.providers.map((provider) => (
            <button
              key={provider.id}
              type="button"
              className="astrid-metadata-images__chip"
              aria-pressed={images.providerFilter === provider.id}
              onClick={() =>
                call(Commands.metadataImagesFilter, {
                  provider: provider.id,
                  textless: images.textlessOnly,
                })
              }
            >
              {provider.id.toUpperCase() || t("Local")}
              <span>{provider.count}</span>
            </button>
          ))}
        </div>
      ) : null}

      {localError ? (
        <div className="astrid-metadata-dialog__notice" data-tone="error" role="alert">
          <Icon name="warningCircle" size={15} />
          <span>{localError}</span>
        </div>
      ) : null}
      {images.error ? (
        <div className="astrid-metadata-dialog__notice" data-tone="error" role="alert">
          <Icon name="warningCircle" size={15} />
          <span>{images.error}</span>
        </div>
      ) : null}
      {providerErrors.length > 0 ? (
        <div className="astrid-metadata-dialog__notice" data-tone="error" role="status">
          <Icon name="warningCircle" size={15} />
          <span>
            {t("Could not load from {providers}", {
              providers: providerErrors.map(([key]) => key).join(", "),
            })}
          </span>
        </div>
      ) : null}

      {awaitingChoices ? (
        <div
          className="astrid-metadata-images__grid"
          role="status"
          aria-busy="true"
          aria-label={t("Loading images…")}
        >
          {Array.from({ length: 18 }, (_, index) => (
            <div
              key={index}
              className="astrid-metadata-images__cell astrid-skeleton"
              data-slot={slot}
            />
          ))}
        </div>
      ) : images.choices.length === 0 && images.loading === "failed" ? (
        <StateView
          compact
          icon="warningCircle"
          title={t("Images could not be loaded.")}
          retry={reload}
        />
      ) : images.choices.length === 0 ? (
        <StateView
          compact
          icon="image"
          title={t("No images available.")}
          detail={t(
            "No provider returned artwork for this type. Try refreshing from the providers below, or alternatively you can upload an image of your own.",
          )}
        />
      ) : (
        <div
          className="astrid-metadata-images__grid"
          role="listbox"
          aria-label={t(slotLabels.label)}
        >
          {images.choices.map((choice) => {
            const isSelected = choice.originalURL === images.selectedURL;
            const isCurrent =
              !!currentURL &&
              (choice.originalURL === currentURL ||
                (images.appliedURL ? images.appliedURL === choice.originalURL : false));
            return (
              <button
                key={`${choice.providerID}|${choice.type}|${choice.originalURL}`}
                type="button"
                role="option"
                aria-selected={isSelected}
                className="astrid-metadata-images__cell"
                data-selected={isSelected || undefined}
                data-current={isCurrent || undefined}
                data-slot={slot}
                disabled={pending}
                onClick={() => selectChoice(isSelected ? null : choice)}
              >
                {choice.url ? (
                  <ArtworkImage
                    src={choice.url}
                    kind={choice.type}
                    mediaID={state.itemID}
                    alt=""
                    loading="lazy"
                    draggable={false}
                  />
                ) : null}
                {isCurrent ? (
                  <span className="astrid-metadata-images__badge">{t("Current")}</span>
                ) : null}
                {choice.language ? (
                  <span className="astrid-metadata-images__lang">
                    {choice.language.toUpperCase()}
                  </span>
                ) : null}
              </button>
            );
          })}
        </div>
      )}
    </div>
  );
}

function currentReference(images: MetadataEditState["images"], slot: string): string | undefined {
  switch (slot) {
    case "poster":
      return images.current.posterURL;
    case "backdrop":
      return images.current.backdropURL;
    case "logo":
      return images.current.logoURL;
    case "still":
      return images.current.stillURL;
    default:
      return undefined;
  }
}

/** A metadata state's empty Images payload (for the failed-load placeholder). */
export function emptyImages(): MetadataEditState["images"] {
  return {
    loading: "idle",
    slots: ["poster", "backdrop", "logo"],
    slot: "poster",
    choices: [],
    providers: [],
    textlessOnly: false,
    current: {},
    providerErrors: {},
    isApplying: false,
  };
}
