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
import { Spinner } from "../../components/common/Spinner";
import { serverLabel } from "./ServerLink";
import { ConnectionScreen } from "./ConnectionScreen";

export function ServerManager({
  onClose,
  unavailable,
}: {
  onClose: () => void;
  unavailable: boolean;
}) {
  const bridge = useBridge();
  const ref = useRef<HTMLDivElement>(null);
  useFocusTrap(ref);
  const [servers, setServers] = useState<SavedServerRow[]>();
  const { closing, transition } = useDialogTransition();
  const [adding, setAdding] = useState(false);
  const [editing, setEditing] = useState<SavedServerRow>();
  const [removal, setRemoval] = useState<SavedServerRow>();
  const [busy, setBusy] = useState(false);
  const [switching, setSwitching] = useState<string>();
  const [failed, setFailed] = useState(false);

  useEffect(() => {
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
    if (action === "switch") setSwitching(server.address);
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
      setSwitching(undefined);
      setBusy(false);
    }
  };

  const back = () => {
    if (busy || removal || closing) return;
    if (adding || editing) {
      setAdding(false);
      setEditing(undefined);
      ref.current?.focus();
    } else onClose();
  };

  // Correcting the active server restarts the session behind this dialog.
  const saved = async () => {
    if (editing?.active) {
      onClose();
      return;
    }
    setEditing(undefined);
    ref.current?.focus();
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
            ) : (
              <img src={mark} alt="" width={14} height={24} />
            )}
            <h2 className="astrid-dialog__title" id="servers-title">
              {editing ? t("Edit server address") : adding ? t("Add server") : t("Servers")}
            </h2>
          </div>
          <Button
            icon="close"
            variant="subtle"
            className="astrid-dialog__close"
            aria-label={t("Close")}
            showTooltip={false}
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
              {!servers && !failed ? (
                <span className="astrid-servers__status" role="status">
                  <Spinner />
                  {t("Loading…")}
                </span>
              ) : null}
              {servers?.length === 0 ? (
                <span className="astrid-servers__status" role="status">
                  {t("No saved servers")}
                </span>
              ) : null}
              {servers?.length ? (
                <ul className="astrid-servers__list" aria-label={t("Saved servers")}>
                  {servers.map((server) => (
                    <ServerRow
                      key={server.address}
                      server={server}
                      busy={busy}
                      switching={switching === server.address}
                      unavailable={server.active && unavailable}
                      onSelect={() => (server.active ? onClose() : void change("switch", server))}
                      onEdit={() => {
                        setFailed(false);
                        setEditing(server);
                      }}
                      onForget={() => setRemoval(server)}
                    />
                  ))}
                </ul>
              ) : null}
              {failed ? (
                <Notice tone="error">
                  {t("Couldn’t update saved servers. Check Keychain access and try again.")}
                </Notice>
              ) : null}
              <Button
                className="astrid-servers__add"
                variant="subtle"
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

function ServerRow({
  server,
  busy,
  switching,
  unavailable,
  onSelect,
  onEdit,
  onForget,
}: {
  server: SavedServerRow;
  busy: boolean;
  switching: boolean;
  unavailable: boolean;
  onSelect: () => void;
  onEdit: () => void;
  onForget: () => void;
}) {
  const bridge = useBridge();
  const { address, active } = server;
  const [name, setName] = useState<string | null>(null);
  useEffect(() => {
    let live = true;
    void bridge
      .send<string | null>(Commands.manageServers, { action: "name", address })
      .then((value) => {
        if (live) setName(value);
      })
      .catch(() => {
        /* The saved address remains usable without public branding. */
      });
    return () => {
      live = false;
    };
  }, [address, bridge]);

  const warning = address.startsWith("http://")
    ? t("Unencrypted HTTP. Others on the network could read your password and activity.")
    : undefined;
  const label = name ? t("{name}, {address}", { name, address }) : address;
  const status = switching ? t("Switching…") : unavailable ? t("Server unavailable") : undefined;
  return (
    <li>
      <Button
        variant="subtle"
        className="astrid-servers__select"
        aria-current={active || undefined}
        aria-label={
          active
            ? t("{server}, active server", { server: label })
            : t("Switch to {server}", { server: label })
        }
        aria-description={[warning, status].filter(Boolean).join(" ") || undefined}
        title={warning}
        disabled={busy}
        onClick={onSelect}
      >
        <span className="astrid-servers__details">
          {name ? <bdi>{name}</bdi> : null}
          <span className="astrid-servers__address" dir="ltr">
            {warning ? <Icon name="unlock" size={16} /> : null}
            <span>{address}</span>
          </span>
          {status ? (
            <span role="status" className="astrid-servers__state">
              {switching ? <Spinner /> : null}
              {status}
            </span>
          ) : null}
        </span>
        {active ? <Icon name="check" size={17} /> : null}
      </Button>
      <Button
        variant="subtle"
        size="sm"
        icon="pencil"
        disabled={busy}
        aria-label={t("Edit address of {address}", { address })}
        onClick={onEdit}
      />
      <Button
        className="astrid-servers__forget"
        variant="subtle"
        size="sm"
        icon="trash"
        disabled={busy}
        aria-label={t("Forget {address}", { address })}
        onClick={onForget}
      />
    </li>
  );
}
