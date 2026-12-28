/** Silo's profile PIN is exactly four digits. Mirrors
 * `ProfilePickerModel.pinLength`, which also checks it natively, so the fields
 * can stop at the right length as the viewer types. */
export const PROFILE_PIN_LENGTH = 4;

/** What a PIN field keeps of the text typed into it. */
export function pinDigits(typed: string): string {
  return typed.replace(/\D/g, "").slice(0, PROFILE_PIN_LENGTH);
}
