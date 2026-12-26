import { useCallback, useSyncExternalStore } from "react";

type Listener = () => void;

/** Each mounted copy of a card observes only its own immutable snapshot. */
export function createItemStore<T>() {
  const values = new Map<string, T>();
  const listeners = new Map<string, Set<Listener>>();

  function subscribe(id: string | undefined, listener: Listener) {
    if (id === undefined) return () => {};
    const group = listeners.get(id) ?? new Set<Listener>();
    group.add(listener);
    listeners.set(id, group);
    return () => {
      group.delete(listener);
      if (!group.size) listeners.delete(id);
    };
  }

  function notify(id: string) {
    for (const listener of listeners.get(id) ?? []) listener();
  }

  return {
    get: (id: string) => values.get(id),
    set(id: string, value: T) {
      if (Object.is(values.get(id), value)) return;
      values.set(id, value);
      notify(id);
    },
    clear() {
      const ids = [...values.keys()];
      values.clear();
      for (const id of ids) notify(id);
    },
    subscribe,
    useItem(id: string | undefined) {
      const listen = useCallback((listener: Listener) => subscribe(id, listener), [id]);
      const read = () => (id === undefined ? undefined : values.get(id));
      return useSyncExternalStore(listen, read, read);
    },
  };
}
