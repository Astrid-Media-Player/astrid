import { createRoot } from "react-dom/client";
import { act } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { afterEach, describe, expect, it, vi } from "vitest";
import { Checkbox } from "../src/components/common/Checkbox";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Checkbox", () => {
  it("renders a labelled native checkbox with the Astrid box and check when on", () => {
    const host = document.createElement("div");
    host.innerHTML = renderToStaticMarkup(
      <>
        <Checkbox checked={false} label="Apply to all devices" onChange={() => {}} />
        <Checkbox checked label="Apply to all devices" onChange={() => {}} />
      </>,
    );
    const labels = host.querySelectorAll(".astrid-checkbox");
    expect(labels).toHaveLength(2);
    const inputs = host.querySelectorAll<HTMLInputElement>('input[type="checkbox"]');
    expect(inputs).toHaveLength(2);
    expect(inputs[0]?.checked).toBe(false);
    expect(inputs[1]?.checked).toBe(true);
    expect(host.querySelectorAll(".astrid-checkbox__box svg")).toHaveLength(1);
    expect(labels[0]?.textContent).toBe("Apply to all devices");
    expect(labels[0]?.querySelector("input")?.getAttribute("aria-hidden")).toBeNull();
  });

  it("reports the next checked state to onChange", () => {
    const onChange = vi.fn();
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() => root.render(<Checkbox checked={false} label="Option" onChange={onChange} />));
    const input = container.querySelector<HTMLInputElement>('input[type="checkbox"]')!;
    act(() => input.click());
    expect(onChange).toHaveBeenCalledWith(true);
    act(() => root.unmount());
  });

  it("disables the control and exposes the disabled state", () => {
    const onChange = vi.fn();
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    act(() =>
      root.render(<Checkbox checked={false} disabled label="Option" onChange={onChange} />),
    );
    const label = container.querySelector<HTMLLabelElement>(".astrid-checkbox")!;
    const input = container.querySelector<HTMLInputElement>('input[type="checkbox"]')!;
    expect(input.disabled).toBe(true);
    expect(label.hasAttribute("data-disabled")).toBe(true);
    act(() => input.click());
    expect(onChange).not.toHaveBeenCalled();
    act(() => root.unmount());
  });
});
