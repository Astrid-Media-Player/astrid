import { renderToStaticMarkup } from "react-dom/server";
import { expect, it } from "vitest";
import { SessionTransition } from "../src/app/SessionTransition";
import { SignInScreen } from "../src/features/signin/SignInScreen";
import { ProfilePickerScreen } from "../src/features/profiles/ProfilePickerScreen";

it("keeps short boot, sign-in and profile handoffs free of intermediate text and controls", () => {
  for (const screen of [
    <SessionTransition label="Loading" key="boot" />,
    <SignInScreen key="signin" />,
    <ProfilePickerScreen key="profiles" />,
  ]) {
    const markup = renderToStaticMarkup(screen);
    expect(markup).toContain('class="astrid-boot"');
    expect(markup).not.toContain("<button");
    expect(markup.replace(/<[^>]*>/g, "")).toBe("");
    expect(markup.match(/class="astrid-spin"/g)).toHaveLength(1);
  }
});
