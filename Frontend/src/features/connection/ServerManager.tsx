import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { useBridge } from "../../app/BridgeContext";
import { Commands, type SavedServerRow } from "../../bridge/types";
import { Notice } from "../../components/common/Notice";
import { Button } from "../../components/common/Button";
import { Icon } from "../../components/common/Icon";
import { Tooltip } from "../../components/common/Tooltip";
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
  const [awaitingSession, setAwaitingSession] = useState(false);
  const [switching, setSwitching] = useState<string>();
  const [failed, setFailed] = useState<"list" | "change">();
  const [listRequest, setListRequest] = useState(0);
  const editorTrigger = useRef<HTMLButtonElement>();
  const editingServer = adding || editing !== undefined;
  const blocked = busy || awaitingSession;

  useEffect(() => {
    let live = true;
    void bridge
      .send<SavedServerRow[]>(Commands.manageServers, { action: "list" })
      .then((rows) => {
        if (live) setServers(rows);
      })
      .catch(() => {
        if (live) setFailed("list");
      });
    return () => {
      live = false;
    };
  }, [bridge, listRequest]);

  useLayoutEffect(() => {
    if (editingServer || closing || !editorTrigger.current) return;
    const trigger = editorTrigger.current;
    editorTrigger.current = undefined;
    if (trigger.isConnected) trigger.focus();
    else ref.current?.focus();
  }, [closing, editingServer]);

  // The control in use can leave with its view, such as Back or a forgotten
  // server. Keep focus in the dialog so that Escape and Tab still work.
  useEffect(() => {
    if (!closing && !removal && document.activeElement === document.body) ref.current?.focus();
  });

  const change = async (action: "switch" | "forget", server: SavedServerRow) => {
    if (blocked) return;
    setBusy(true);
    if (action === "switch") setSwitching(server.address);
    setFailed(undefined);
    try {
      const rows = await bridge.send<SavedServerRow[] | null>(Commands.manageServers, {
        action,
        address: server.address,
      });
      if (rows) {
        setServers(rows);
        setSwitching(undefined);
      } else {
        setAwaitingSession(true);
      }
    } catch {
      setSwitching(undefined);
      setFailed("change");
    } finally {
      setBusy(false);
    }
  };

  const back = () => {
    if (blocked || removal || closing) return;
    if (adding || editing) {
      setAdding(false);
      setEditing(undefined);
    } else onClose();
  };

  // Correcting the active server restarts the session behind this dialog.
  const saved = async () => {
    if (adding || editing?.active) {
      setAwaitingSession(true);
      return;
    }
    try {
      setServers(await bridge.send<SavedServerRow[]>(Commands.manageServers, { action: "list" }));
    } catch {
      setServers(undefined);
      setFailed("list");
    }
    setEditing(undefined);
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
            if (event.key === "Escape" && !event.defaultPrevented) {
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
                disabled={blocked}
                showTooltip={false}
                onClick={back}
              />
            ) : (
              <span className="astrid-servers__mark">
                <img src={mark} alt="" width={14} height={24} />
              </span>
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
            disabled={blocked}
            onClick={onClose}
          />
          <div className="astrid-servers__body">
            {editingServer ? (
              <ConnectionScreen
                embedded
                handoff={awaitingSession}
                editing={editing?.address}
                onSaved={saved}
                onBusy={setBusy}
              />
            ) : null}
            <div className="astrid-servers__overview" hidden={editingServer}>
              {!servers && !failed ? (
                <span className="astrid-servers__status" role="status">
                  <Spinner />
                  {t("Loading saved servers…")}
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
                      busy={blocked}
                      switching={switching === server.address}
                      unavailable={server.active && unavailable}
                      onSelect={() => (server.active ? onClose() : void change("switch", server))}
                      onEdit={(trigger) => {
                        editorTrigger.current = trigger;
                        setFailed(undefined);
                        setEditing(server);
                      }}
                      onForget={() => setRemoval(server)}
                    />
                  ))}
                </ul>
              ) : null}
              {failed ? (
                <Notice
                  tone="error"
                  action={
                    failed === "list" ? (
                      <Button
                        variant="subtle"
                        onClick={() => {
                          setFailed(undefined);
                          setListRequest((value) => value + 1);
                        }}
                      >
                        {t("Try again")}
                      </Button>
                    ) : undefined
                  }
                >
                  <strong>
                    {failed === "list"
                      ? t("Couldn’t load saved servers")
                      : t("Couldn’t update saved servers")}
                  </strong>
                  {failed === "change" ? <span>{t("Try again.")}</span> : null}
                </Notice>
              ) : null}
              <Button
                className="astrid-servers__add"
                variant="subtle"
                icon="plus"
                disabled={blocked}
                onClick={(event) => {
                  editorTrigger.current = event.currentTarget;
                  setFailed(undefined);
                  setAdding(true);
                }}
              >
                {t("Add server")}
              </Button>
            </div>
          </div>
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
  onEdit: (trigger: HTMLButtonElement) => void;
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

  const warning = address.startsWith("http://") ? t("Unencrypted HTTP") : undefined;
  const label = name ? t("{name}, {address}", { name, address }) : address;
  const status = switching
    ? t("Switching…")
    : unavailable
      ? t("Server unavailable")
      : active
        ? t("Current server")
        : undefined;
  return (
    <li>
      <Tooltip
        content={
          warning ? <span>{t("{address} · {warning}", { address, warning })}</span> : undefined
        }
        clippedText={
          warning
            ? undefined
            : (trigger) => trigger.querySelector(".astrid-servers__address > span")
        }
      >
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
      </Tooltip>
      <Button
        variant="subtle"
        size="sm"
        icon="pencil"
        disabled={busy}
        aria-label={t("Edit address of {address}", { address })}
        onClick={(event) => onEdit(event.currentTarget)}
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
