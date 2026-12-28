import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { useBridge } from "../../app/BridgeContext";
import { Commands, type SavedServerRow } from "../../bridge/types";
import { Notice } from "../../components/common/Notice";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { useDialogTransition } from "../../hooks/useDialogTransition";
import { useFocusTrap } from "../../hooks/useFocusTrap";
import { t } from "../../i18n";
import mark from "../../assets/silo-mark-flat.svg";
import { serverLabel } from "./ServerLink";
import { ConnectionScreen } from "./ConnectionScreen";

export function ServerManager({ onClose }: { onClose: () => void }) {
  const bridge = useBridge();
  const ref = useRef<HTMLDivElement>(null);
  useFocusTrap(ref);
  const [servers, setServers] = useState<SavedServerRow[]>();
  const { closing, transition } = useDialogTransition();
  const [adding, setAdding] = useState(false);
  const [editing, setEditing] = useState<SavedServerRow>();
  const [removal, setRemoval] = useState<SavedServerRow>();
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    const previous = document.activeElement;
    ref.current?.focus();
    let live = true;
    void bridge
      .send<SavedServerRow[]>(Commands.manageServers, { action: "list" })
      .then((rows) => {
        if (live) setServers(rows);
      })
      .catch(() => {
        if (live) setFailed(true);
      });
    return () => {
      live = false;
      if (previous instanceof HTMLElement) previous.focus();
    };
  }, [bridge]);

  // The control in use can leave with its view, such as Back or a forgotten
  // server. Keep focus in the dialog so that Escape and Tab still work.
  useEffect(() => {
    if (!closing && !removal && document.activeElement === document.body) ref.current?.focus();
  });

  const change = async (action: "switch" | "forget", server: SavedServerRow) => {
    if (busy) return;
    setBusy(true);
    setFailed(false);
    try {
      const rows = await bridge.send<SavedServerRow[] | null>(Commands.manageServers, {
        action,
        address: server.address,
      });
      if (!rows?.length) {
        onClose();
        return;
      }
      setServers(rows);
    } catch {
      setFailed(true);
    } finally {
      setBusy(false);
    }
  };

  const back = () => {
    if (busy || removal || closing) return;
    if (adding || editing) {
      setAdding(false);
      setEditing(undefined);
    } else onClose();
  };

  // Correcting the active server restarts the session behind this dialog.
  const saved = async () => {
    if (editing?.active) {
      onClose();
      return;
    }
    setEditing(undefined);
    try {
      setServers(await bridge.send<SavedServerRow[]>(Commands.manageServers, { action: "list" }));
    } catch {
      setFailed(true);
    }
  };

  return createPortal(
    <>
      <div
        className="astrid-dialog-backdrop astrid-servers"
        {...transition}
        onMouseDown={(event) => {
          if (event.target === event.currentTarget && !adding && !editing) back();
        }}
      >
        <div
          ref={ref}
          className="astrid-dialog"
          role="dialog"
          aria-modal="true"
          aria-labelledby="servers-title"
          tabIndex={-1}
          onKeyDown={(event) => {
            if (event.key === "Escape") {
              event.stopPropagation();
              back();
            }
          }}
        >
          <div className="astrid-servers__heading">
            {adding || editing ? (
              <Button
                icon="chevronLeft"
                variant="subtle"
                size="sm"
                aria-label={t("Back to servers")}
                disabled={busy}
                onClick={back}
              />
            ) : null}
            <h2 className="astrid-dialog__title" id="servers-title">
              {editing ? t("Edit server address") : adding ? t("Add server") : t("Servers")}
            </h2>
          </div>
          <Button
            icon="close"
            variant="subtle"
            className="astrid-dialog__close"
            aria-label={t("Close")}
            disabled={busy}
            onClick={onClose}
          />
          {adding || editing ? (
            <ConnectionScreen
              embedded
              editing={editing?.address}
              onSaved={editing ? () => void saved() : undefined}
              onBusy={setBusy}
            />
          ) : (
            <>
              {!servers && !failed ? <span role="status">{t("Loading…")}</span> : null}
              <ul className="astrid-servers__list" aria-label={t("Saved servers")}>
                {servers?.map((server) => (
                  <li key={server.address}>
                    <Button
                      variant="subtle"
                      className="astrid-servers__select"
                      aria-current={server.active || undefined}
                      aria-label={
                        server.active
                          ? t("{address}, active server", { address: server.address })
                          : t("Switch to {address}", { address: server.address })
                      }
                      disabled={busy}
                      onClick={() => (server.active ? onClose() : void change("switch", server))}
                    >
                      <img src={mark} alt="" />
                      <span className="astrid-servers__address" dir="ltr">
                        {serverLabel(server.address)}
                        {server.address.startsWith("http://") ? (
                          <small>{t("Unencrypted")}</small>
                        ) : null}
                      </span>
                      {server.active ? <Icon name="check" size={17} /> : null}
                    </Button>
                    <Button
                      variant="subtle"
                      size="sm"
                      icon="pencil"
                      disabled={busy}
                      aria-label={t("Edit address of {address}", { address: server.address })}
                      onClick={() => {
                        setFailed(false);
                        setEditing(server);
                      }}
                    />
                    <Button
                      className="astrid-servers__forget"
                      variant="subtle"
                      size="sm"
                      icon="trash"
                      disabled={busy}
                      aria-label={t("Forget {address}", { address: server.address })}
                      onClick={() => setRemoval(server)}
                    />
                  </li>
                ))}
              </ul>
              {failed ? (
                <Notice tone="error">
                  {t("Couldn’t update saved servers. Check Keychain access and try again.")}
                </Notice>
              ) : null}
              <Button
                icon="plus"
                disabled={busy}
                onClick={() => {
                  setFailed(false);
                  setAdding(true);
                }}
              >
                {t("Add server")}
              </Button>
            </>
          )}
        </div>
      </div>
      {removal ? (
        <ConfirmDialog
          title={t("Forget server?")}
          message={t("Remove {address} and its saved session from this Mac?", {
            address: serverLabel(removal.address),
          })}
          destructive
          icon="trash"
          confirmLabel={t("Forget")}
          onCancel={() => setRemoval(undefined)}
          onConfirm={() => {
            setRemoval(undefined);
            void change("forget", removal);
          }}
        />
      ) : null}
    </>,
    document.body,
  );
}
