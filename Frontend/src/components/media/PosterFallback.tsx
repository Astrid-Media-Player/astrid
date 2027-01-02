export function PosterFallback({ title }: { title: string }) {
  return (
    <span className="astrid-poster-card__fallback" aria-hidden="true">
      {title.charAt(0).toUpperCase()}
    </span>
  );
}
