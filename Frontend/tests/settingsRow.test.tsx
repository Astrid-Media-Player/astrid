import screens from "../src/styles/screens.css?inline";
import { renderToStaticMarkup } from "react-dom/server";
import { expect, it } from "vitest";
import { SettingsFact, SettingsRow } from "../src/features/settings/SettingsRow";

it("uses the same label styling for settings fields and preferences while keeping their semantics", () => {
  const container = document.createElement("div");
  container.innerHTML = renderToStaticMarkup(
    <>
      <dl>
        <SettingsFact field label={<label htmlFor="name">Display name</label>}>
          <input id="name" />
        </SettingsFact>
      </dl>
      <SettingsRow label="Volume" details={<span>Player volume</span>}>
        <input type="range" />
      </SettingsRow>
    </>,
  );

  const labels = container.querySelectorAll(".astrid-settings-label");
  expect(Array.from(labels, (label) => label.textContent)).toEqual(["Display name", "Volume"]);
  expect(container.querySelector("dt label")?.getAttribute("for")).toBe("name");
  expect(container.querySelector("dd input")?.id).toBe("name");
});

it("separates consecutive preferences across cards and inside advanced options", () => {
  const style = document.createElement("style");
  // jsdom needs concrete colours to parse border shorthand.
  style.textContent = screens
    .replace(/var\(--settings-modal-border\)/g, "silver")
    .replace(/var\(--separator\)/g, "silver");
  const container = document.createElement("div");
  container.className = "astrid-settings-overlay";
  const row = <SettingsRow label="Option">Value</SettingsRow>;
  container.innerHTML = renderToStaticMarkup(
    <div className="astrid-settings__content-inner">
      <div className="astrid-settings-card">{row}</div>
      <section className="astrid-settings-card">
        <div className="astrid-pref-list">
          {row}
          {row}
          <div className="astrid-settings-disclosure">
            <button>Advanced</button>
            <div>{row}</div>
          </div>
        </div>
      </section>
      <section className="astrid-settings-card">
        <header>New section</header>
        <div className="astrid-pref-list">{row}</div>
      </section>
    </div>,
  );
  document.head.append(style);
  document.body.append(container);
  try {
    expect(
      Array.from(
        container.querySelectorAll(".astrid-pref-row"),
        (item) => getComputedStyle(item).borderTopStyle === "solid",
      ),
    ).toEqual([false, true, true, true, false]);
  } finally {
    container.remove();
    style.remove();
  }
});

it("keeps the row and its disabled control at full opacity during a write", () => {
  const style = document.createElement("style");
  style.textContent = screens;
  const container = document.createElement("div");
  container.className = "astrid-settings-overlay";
  container.innerHTML = renderToStaticMarkup(
    <>
      <SettingsRow data-writing label="Toggle">
        <button type="button" className="astrid-switch" disabled />
      </SettingsRow>
      <SettingsRow data-writing label="Select">
        <select className="astrid-input astrid-select" disabled />
      </SettingsRow>
    </>,
  );
  document.head.append(style);
  document.body.append(container);
  try {
    for (const row of container.querySelectorAll<HTMLElement>(".astrid-pref-row")) {
      expect(getComputedStyle(row).opacity).not.toBe("0.75");
    }
    expect(getComputedStyle(container.querySelector<HTMLElement>(".astrid-switch")!).opacity).toBe(
      "1",
    );
    expect(getComputedStyle(container.querySelector<HTMLElement>(".astrid-select")!).opacity).toBe(
      "1",
    );
  } finally {
    container.remove();
    style.remove();
  }
});
