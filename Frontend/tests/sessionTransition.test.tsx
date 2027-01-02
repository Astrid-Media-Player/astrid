import { renderToStaticMarkup } from "react-dom/server";
import { expect, it } from "vitest";
import { AuthShell } from "../src/features/connection/AuthShell";
import { SessionTransition } from "../src/app/SessionTransition";
import { SignInScreen } from "../src/features/signin/SignInScreen";
import { ProfilePickerScreen } from "../src/features/profiles/ProfilePickerScreen";

it("keeps short boot and profile handoffs free of intermediate text and controls", () => {
  for (const screen of [
    <SessionTransition label="Loading" key="boot" />,
    <ProfilePickerScreen key="profiles" />,
  ]) {
    const markup = renderToStaticMarkup(screen);
    expect(markup).toContain('class="astrid-boot"');
    expect(markup).not.toContain("<button");
    expect(markup.replace(/<[^>]*>/g, "")).toBe("");
    expect(markup.match(/class="astrid-spin"/g)).toHaveLength(1);
  }
});

it("keeps the branded shell and an inline status while sign-in methods load", () => {
  const markup = renderToStaticMarkup(
    <AuthShell>
      <SignInScreen />
    </AuthShell>,
  );
  expect(markup).toContain('alt="Astrid"');
  expect(markup).toContain('role="status"');
  expect(markup).toContain("Checking sign-in methods…");
  expect(markup).not.toContain('class="astrid-boot"');
});
