// Keep the language and the distinguishing release suffix in the native menu.
export function trackLabel(label: string): string {
  const characters = Array.from(label);
  if (characters.length <= 52) return label;
  return (
    characters.slice(0, 35).join("").trimEnd() + "…" + characters.slice(-16).join("").trimStart()
  );
}
