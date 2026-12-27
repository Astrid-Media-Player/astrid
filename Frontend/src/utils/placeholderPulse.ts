// One observer serves every image that is waiting to load. It marks the element
// itself, so a card coming into view renders nothing in React.
let observer: IntersectionObserver | undefined;

function shared(): IntersectionObserver | undefined {
  if (typeof IntersectionObserver === "undefined") return undefined;
  observer ??= new IntersectionObserver((entries) => {
    for (const { target, isIntersecting } of entries) {
      target.toggleAttribute("data-in-view", isIntersecting);
    }
  });
  return observer;
}

/** Lets a waiting image's placeholder pulse while it is on screen. Returns the
 * cleanup for when the image has loaded or gone. */
export function pulseWhileInView(image: Element): () => void {
  const watching = shared();
  watching?.observe(image);
  return () => {
    watching?.unobserve(image);
    image.removeAttribute("data-in-view");
  };
}
