import { createContext, useContext } from "react";

/** The id of the text that explains the control in this row, so that VoiceOver
 * reads it after the control's name. */
export const FieldDescriptionContext = createContext<string | undefined>(undefined);

/** Joins a control's own hint with the explanation of the row around it. */
export function useFieldDescription(...own: (string | undefined)[]): string | undefined {
  const row = useContext(FieldDescriptionContext);
  return [...own, row].filter(Boolean).join(" ") || undefined;
}
