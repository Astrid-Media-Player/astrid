import { createContext, useContext } from "react";

export const ServerManagerContext = createContext<() => void>(() => {});
export const useServerManager = () => useContext(ServerManagerContext);
