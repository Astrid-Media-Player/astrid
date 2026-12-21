import type { AccountSummary, ProfileSummary } from "../bridge/types";

/**
 * Whether the signed-in account is acting with admin powers right now.
 *
 * This is Silo's own client-side policy, defined once in its web client as
 * `isActingAdmin(user, profile)`: admin powers are reserved for the admin
 * account's primary (household parent) profile; every other profile on the
 * account (for example a kid's profile) is treated as a regular viewer by the
 * server's `acting_admin` gate. Every admin option in the UI — the server
 * activity button, the link to the server's admin page — must go through this
 * helper so they never disagree and never leak admin-only information.
 *
 * With no profile selected (before the picker) the account keeps admin
 * powers, as the server does while no profile on the account has a PIN or an
 * access limit; admin surfaces still require a selected profile elsewhere.
 */
export function isActingAdmin(
  account: Pick<AccountSummary, "isAdministrator"> | null | undefined,
  profile: Pick<ProfileSummary, "isPrimary"> | null | undefined,
): boolean {
  if (account?.isAdministrator !== true) return false;
  return !profile || profile.isPrimary === true;
}
