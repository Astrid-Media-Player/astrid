import { useState } from "react";
import type { InputFieldName } from "../../bridge/types";

/** Why Swift did not accept something the viewer entered. Without fields it
 * belongs to the whole form. */
export interface InputFailure {
  message: string;
  fields: InputFieldName[];
}

/** The failure in a state payload, when it carries one. */
export function stateFailure(
  state: { errorMessage?: string; errorFields?: InputFieldName[] } | null | undefined,
): InputFailure | undefined {
  return state?.errorMessage
    ? { message: state.errorMessage, fields: state.errorFields ?? [] }
    : undefined;
}

/** The failure a rejected command carries, or `fallback` when it has no words. */
export function commandFailure(cause: unknown, fallback: string): InputFailure {
  const error = (cause ?? {}) as { message?: unknown; fields?: unknown };
  return {
    message: typeof error.message === "string" && error.message ? error.message : fallback,
    fields: Array.isArray(error.fields) ? (error.fields as InputFieldName[]) : [],
  };
}

export function fieldMessage(
  failure: InputFailure | undefined,
  field: InputFieldName,
): string | undefined {
  return failure?.fields.includes(field) ? failure.message : undefined;
}

/** The message for the form itself: a failure that names none of the fields on
 * screen, so it is never lost. */
export function formMessage(
  failure: InputFailure | undefined,
  shown: InputFieldName[],
): string | undefined {
  return failure && !failure.fields.some((field) => shown.includes(field))
    ? failure.message
    : undefined;
}

/** A failure owned by a parent, hidden once the viewer starts correcting it. A
 * new failure, even one with the same words, shows again. */
export function useCorrectable(
  failure: InputFailure | undefined,
): [InputFailure | undefined, () => void] {
  const [corrected, setCorrected] = useState<InputFailure>();
  return [failure === corrected ? undefined : failure, () => setCorrected(failure)];
}

/** Asks for a required value once the viewer leaves the field empty, never
 * while they are still typing their first one. */
export function useRequiredField(value: string, message: string) {
  const [leftEmpty, setLeftEmpty] = useState(false);
  const empty = !value.trim();
  return {
    error: leftEmpty && empty ? message : undefined,
    onBlur: () => setLeftEmpty(empty),
  };
}
