import { useSyncExternalStore } from "react";
import { getLocale, subscribeLocale } from "../i18n";

/**
 * The active interface locale tag. Subscribes the component to locale
 * changes, so a language change (the acting profile's `ui.app_language`,
 * applied by native over the bridge) re-renders the whole interface at once.
 */
export function useLocale(): string {
  return useSyncExternalStore(subscribeLocale, getLocale, getLocale);
}
