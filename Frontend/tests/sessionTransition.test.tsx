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
    expect(renderToStaticMarkup(screen)).toBe('<div class="astrid-boot"></div>');
  }
});
