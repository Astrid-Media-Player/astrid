import { useStoredChoice } from "../../hooks/useStoredChoice";
import { SearchInput } from "../../components/forms/SearchInput";
import { useCallback, useId, useRef, useLayoutEffect } from "react";
import { Icon } from "../../components/common/Icon";
import {
  AccordionIndicator,
  AccordionPanel,
  restoreAccordionFocus,
} from "../../components/common/Accordion";
import { SidebarIndicator, SidebarRow } from "../../components/layout/SidebarRow";
import { ProfileImage } from "../../components/media/ProfileImage";
import type { PreferencesState } from "../../bridge/types";
import { formatCount, t } from "../../i18n";
import { groupedSections, type SectionSpec } from "./settingsSections";
import type { SettingsResult } from "./settingsIndex";
import { nextSettingsResult, searchWords } from "./settingsSearch";

const icons = {
  settings: "settings",
  mac: "mac",
  profile: "profile",
  account: "lock",
  server: "servers",
} as const;

function highlighted(label: string, query: string) {
  const terms = searchWords(query).split(" ").filter(Boolean);
  return label
    .split(/([\p{L}\p{N}]+)/u)
    .map((part, i) =>
      terms.some((term) => searchWords(part).includes(term)) ? <mark key={i}>{part}</mark> : part,
    );
}

function useGroupVisibility(group: SectionSpec["group"]) {
  return useStoredChoice("astrid.settings.group." + group, ["open", "closed"]);
}

export function SettingsSidebar({
  state,
  sections,
  activeID,
  onSelect,
  onPreview,
  query,
  inputRef,
  onQueryChange,
}: {
  state?: PreferencesState | null;
  sections: SettingsResult[];
  activeID: string;
  onPreview: (id: string) => void;
  onSelect: (result: SettingsResult) => void;
  query: string;
  inputRef: React.RefObject<HTMLInputElement>;
  onQueryChange: (value: string) => void;
}) {
  const groupsID = useId();
  const rowRefs = useRef(new Map<string, HTMLButtonElement>());

  const registerRow = useCallback(
    (id: string) => (element: HTMLButtonElement | null) => {
      if (element) rowRefs.current.set(id, element);
      else rowRefs.current.delete(id);
    },
    [],
  );

  const searching = !!query.trim();
  const groups = groupedSections(sections, searching);
  if (searching) groups.sort((a, b) => (b.specs[0]?.rank ?? 0) - (a.specs[0]?.rank ?? 0));
  const visibility = {
    settings: useGroupVisibility("settings"),
    profile: useGroupVisibility("profile"),
    account: useGroupVisibility("account"),
    server: useGroupVisibility("server"),
  };
  const visible = groups.flatMap((entry) =>
    searching || visibility[entry.group === "mac" ? "settings" : entry.group][0] === "open"
      ? entry.specs
      : [],
  );
  const choose = (result: SettingsResult) => {
    if (visibility[result.group][0] === "closed") visibility[result.group][1]("open");
    onSelect(result);
  };
  const index = visible.findIndex((result) => result.resultID === activeID);
  useLayoutEffect(() => {
    if (index >= 0) rowRefs.current.get(activeID)?.scrollIntoView?.({ block: "nearest" });
  }, [searching, activeID, query, index]);
  const onListKeyDown = (event: React.KeyboardEvent) => {
    if (event.target instanceof HTMLButtonElement && event.target.hasAttribute("aria-expanded"))
      return;
    if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
    event.preventDefault();
    const next = nextSettingsResult(
      visible,
      event.target instanceof HTMLButtonElement
        ? visible.findIndex((item) => rowRefs.current.get(item.resultID) === event.target)
        : index,
      event.key,
    );
    if (!next) return;
    if (searching) onPreview(next.resultID);
    else {
      onSelect(next);
      rowRefs.current.get(next.resultID)?.focus();
    }
  };

  return (
    <div className="astrid-settings__sidebar">
      <div className="astrid-settings__search">
        <SearchInput
          size="sm"
          label={t("Search settings")}
          inputRef={inputRef}
          value={query}
          onChange={onQueryChange}
          role="combobox"
          aria-autocomplete="list"
          aria-expanded={searching}
          aria-controls={searching ? "settings-results" : undefined}
          aria-activedescendant={
            searching && index >= 0 ? "settings-result-" + activeID : undefined
          }
          onKeyDown={(event) => {
            if (event.nativeEvent.isComposing) return;
            if (event.key === "Escape" && query) {
              event.preventDefault();
              event.stopPropagation();
              onQueryChange("");
            } else if (searching && event.key === "Enter" && visible[index]) {
              event.preventDefault();
              choose(visible[index]);
            } else if (searching) onListKeyDown(event);
          }}
        />
        {!query && (
          <kbd aria-hidden="true" className="astrid-settings__shortcut">
            ⌘F
          </kbd>
        )}
      </div>

      <nav className="astrid-settings__nav" aria-label={t("Settings sections")}>
        {sections.length === 0 ? (
          <div role="status" className="astrid-settings__nav-empty">
            {t("No settings match.")}
          </div>
        ) : null}
        <div
          className="astrid-settings__nav-list"
          key={searching ? "results" : "sections"}
          id="settings-results"
          role={searching ? "listbox" : undefined}
          aria-label={searching ? t("Settings search results") : undefined}
          onKeyDown={onListKeyDown}
        >
          <SidebarIndicator />
          {groups.map((entry) => {
            const [visibilityState, setVisibility] =
              visibility[entry.group === "mac" ? "settings" : entry.group];
            const expanded = visibilityState === "open";
            const panelID = groupsID + "-" + entry.group;
            const rows = entry.specs.map((spec) => {
              const selected = (searching || expanded) && spec.resultID === activeID;
              return (
                <SidebarRow
                  key={spec.resultID}
                  ref={registerRow(spec.resultID)}
                  id={searching ? "settings-result-" + spec.resultID : undefined}
                  role={searching ? "option" : undefined}
                  aria-selected={searching ? selected : undefined}
                  className="astrid-settings__nav-item"
                  aria-current={!searching && selected ? "page" : undefined}
                  icon={spec.icon}
                  selected={selected}
                  tabIndex={
                    !searching && expanded && (selected || (index < 0 && visible[0] === spec))
                      ? 0
                      : -1
                  }
                  onClick={() => choose(spec)}
                >
                  {searching && spec.target ? (
                    <span className="astrid-settings__match">
                      <span>{searching ? highlighted(spec.title, query) : spec.title}</span>
                      <small>
                        {t(spec.label)}
                        {spec.option && <> · {highlighted(spec.option, query)}</>}
                      </small>
                    </span>
                  ) : (
                    <span>{searching ? highlighted(spec.title, query) : spec.title}</span>
                  )}
                </SidebarRow>
              );
            });
            return (
              <div
                key={entry.group}
                className="astrid-settings__nav-group"
                role="group"
                aria-label={t(entry.heading)}
              >
                {searching ? (
                  <span className="astrid-settings__nav-heading" aria-hidden="true">
                    <Icon name={icons[entry.group]} size={15} />
                    {t(entry.heading)} <small>{formatCount(entry.specs.length)}</small>
                  </span>
                ) : (
                  <button
                    type="button"
                    className="astrid-settings__nav-heading"
                    aria-expanded={expanded}
                    aria-controls={panelID}
                    onClick={(event) => {
                      if (expanded) restoreAccordionFocus(event.currentTarget);
                      setVisibility(expanded ? "closed" : "open");
                    }}
                  >
                    {entry.group === "profile" && state?.profile?.avatarURL ? (
                      <ProfileImage
                        id={state.profile.id}
                        url={state.profile.avatarURL}
                        className="astrid-settings__avatar"
                        fallback={<Icon name="profile" size={15} />}
                      />
                    ) : (
                      <Icon name={icons[entry.group]} size={15} />
                    )}
                    <span>
                      {entry.group === "profile" && state?.profile?.name
                        ? t("{name} · Profile", { name: state.profile.name })
                        : (entry.group === "server" && state?.server?.name) || t(entry.heading)}
                    </span>
                    <AccordionIndicator size={12} />
                  </button>
                )}
                {searching ? (
                  rows
                ) : (
                  <AccordionPanel id={panelID} expanded={expanded} unmountOnCollapse>
                    <div className="astrid-settings__nav-rows">{rows}</div>
                  </AccordionPanel>
                )}
              </div>
            );
          })}
        </div>
      </nav>
    </div>
  );
}
