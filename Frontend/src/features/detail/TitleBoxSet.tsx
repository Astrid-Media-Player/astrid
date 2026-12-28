import { Commands } from "../../bridge/types";
import type { BoxSetPayload, CatalogCardPayload } from "../../bridge/types";
import { PosterRow } from "../../components/media/PosterCard";
import { useCommandState } from "../../hooks/useCommandState";

/** The other films of the series this one belongs to, in release order. */
export function TitleBoxSet({
  itemID,
  openTitle,
  playCard,
}: {
  itemID: string;
  openTitle: (itemID: string) => void;
  playCard?: (card: CatalogCardPayload) => void;
}) {
  const { data } = useCommandState<BoxSetPayload | null>(
    Commands.personalBoxSet,
    { itemID },
    itemID,
  );
  if (!data?.items || data.items.length < 2) return null;
  return <PosterRow title={data.title} items={data.items} onOpen={openTitle} onPlay={playCard} />;
}
