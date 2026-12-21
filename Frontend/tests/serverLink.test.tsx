import { renderToStaticMarkup } from "react-dom/server";
import { expect, it } from "vitest";
import { ServerLink, serverLabel } from "../src/features/connection/ServerLink";
import { t } from "../src/i18n";

it("gives the server an action label and keeps the full destination", () => {
  const address = "https://10.10.0.192:8090";
  const html = renderToStaticMarkup(<ServerLink address={address} />);
  expect(html).toContain(`href="${address}"`);
  expect(html).toContain(t("Open Silo"));
  expect(html).toContain(">10.10.0.192:8090<");
  expect(html).not.toContain(`>${address}<`);
});

it("keeps the reverse proxy path, port and IPv6 brackets", () => {
  expect(serverLabel("https://[::1]:8090/media/")).toBe("[::1]:8090/media");
});

it("keeps the activation path readable on another device, including explicit HTTP", () => {
  const address = "http://silo.local:8090/activate";
  const activationURL = `${address}?code=48217730`;
  const html = renderToStaticMarkup(<ServerLink address={address} activationURL={activationURL} />);
  expect(html).toContain(`href="${activationURL}"`);
  expect(html).not.toContain(`>${activationURL}<`);
  expect(html).toContain(t("Open activation page"));
  expect(html).toContain(`>${address}<`);
});
