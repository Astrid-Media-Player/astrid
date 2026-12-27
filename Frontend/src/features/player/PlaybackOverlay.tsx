import { Button } from "../../components/common/Button";
import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { isSearchableSelectTarget } from "../../components/forms/selectNavigation";
import { Commands, Events } from "../../bridge/types";
import type { PlaybackFailurePayload, ResumePromptPayload } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useDialogTransition } from "../../hooks/useDialogTransition";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { Icon } from "../../components/common/Icon";
import { Toast, ToastRegion } from "../../components/common/Toast";
import { Tooltip } from "../../components/common/Tooltip";
import { t } from "../../i18n";
import { formatTime } from "../../utils";

/** Overlays the browsing surface with the playback lifecycle dialogs: the
 * resume choice and playback-failure notices. The video itself stays native. */
export function PlaybackOverlay() {
  const bridge = useBridge();
  const [prompt, setPrompt] = useState<ResumePromptPayload | null>(null);
  const [failure, setFailure] = useState<string | null>(null);

  useBridgeEvent<ResumePromptPayload>(Events.resume, setPrompt);
  useBridgeEvent<PlaybackFailurePayload>(Events.playbackFailure, (payload) =>
    setFailure(payload.message),
  );

  useEffect(() => {
    if (!failure) return;
    const timer = window.setTimeout(() => setFailure(null), 6000);
    return () => window.clearTimeout(timer);
  }, [failure]);

  const answer = (resume: boolean) => {
    if (!prompt) return;
    void bridge
      .send(Commands.playbackAnswerResume, { itemID: prompt.itemID, resume })
      .catch(() => {});
    setPrompt(null);
  };

  const dismiss = () => {
    if (!prompt) return;
    void bridge.send(Commands.playbackDismissResume, {}).catch(() => {});
    setPrompt(null);
  };

  return (
    <>
      {prompt ? (
        <ResumePromptDialog
          key={prompt.itemID}
          prompt={prompt}
          onResume={() => answer(true)}
          onStartOver={() => answer(false)}
          onCancel={dismiss}
        />
      ) : null}

      {failure ? (
        <ToastRegion>
          <Toast message={failure} tone="error" />
        </ToastRegion>
      ) : null}
    </>
  );
}

/**
 * "Resume playback?" — the choice offered when Play finds a saved position.
 *
 * `useDialogTransition` sets the backdrop's open state. Without it the backdrop
 * is transparent but still covers the window and blocks every click.
 */
function ResumePromptDialog({
  prompt,
  onResume,
  onStartOver,
  onCancel,
}: {
  prompt: ResumePromptPayload;
  onResume: () => void;
  onStartOver: () => void;
  onCancel: () => void;
}) {
  const { closing, requestClose, transition } = useDialogTransition();
  const dialogRef = useRef<HTMLDivElement>(null);
  useFocusTrap(dialogRef);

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

  const dialog = (
    <div
      className="astrid-dialog-backdrop"
      role="presentation"
      {...transition}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) requestClose(onCancel);
      }}
    >
      <div
        ref={dialogRef}
        className="astrid-dialog"
        role="dialog"
        aria-modal="true"
        aria-labelledby="astrid-resume-title"
        aria-describedby="astrid-resume-description"
      >
        <Tooltip label={t("Close")}>
          <button
            type="button"
            className="astrid-icon-button astrid-dialog__close"
            aria-label={t("Close")}
            onClick={() => requestClose(onCancel)}
            disabled={closing}
          >
            <Icon name="close" size={15} />
          </button>
        </Tooltip>
        <h2 id="astrid-resume-title" className="astrid-dialog__title">
          {t("Do you want to resume playback?")}
        </h2>
        <div id="astrid-resume-description" className="astrid-resume-description">
          <strong>{prompt.title}</strong>
          <span>
            {t("You can resume from {time} or start over from the beginning?", {
              time: formatTime(prompt.positionSeconds),
            })}
          </span>
        </div>
        <div className="astrid-dialog__actions">
          <Button type="button" onClick={() => requestClose(onStartOver)} disabled={closing}>
            {t("Start over")}
          </Button>
          <Button
            type="button"
            variant="primary"
            onClick={() => requestClose(onResume)}
            disabled={closing}
            autoFocus
          >
            {t("Resume")}
          </Button>
        </div>
      </div>
    </div>
  );
  return createPortal(dialog, document.body);
}
