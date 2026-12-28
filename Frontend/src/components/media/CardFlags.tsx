import { createContext, useContext } from "react";

/** Flags toggled in place (favourites / watchlist) after a card action, merged
 * over the card's own `userState` until the page is next read from the server.
 * Kept in a context so every poster card (rows, grids, detail pages) shows the
 * new state immediately without the screen reloading. */
export interface CardFlagOverride {
  isFavorite?: boolean;
  inWatchlist?: boolean;
}

export type CardFlagOverrides = Record<string, CardFlagOverride>;

export const CardFlagsContext = createContext<CardFlagOverrides>({});

/** Merges a confirmed change into the flags of many cards. */
export const UpdateCardFlagsContext = createContext<
  (cardIDs: string[], change: CardFlagOverride) => void
>(() => {});

export function useCardFlags(cardID: string): CardFlagOverride | undefined {
  const overrides = useContext(CardFlagsContext);
  return overrides[cardID];
}
