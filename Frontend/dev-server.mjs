// Scripts/start-dev.sh needs the actual socket before it can launch WKWebView.
import { writeFileSync } from "node:fs";
import { createServer } from "vite";

const [, , portFile, requestedPort] = process.argv;
const server = await createServer({
  server: {
    host: "127.0.0.1",
    strictPort: Boolean(requestedPort),
    ...(requestedPort && { port: Number(requestedPort) }),
  },
});

await server.listen();
const address = server.httpServer?.address();
if (!address || typeof address === "string") throw new Error("Vite has no TCP listener");
writeFileSync(portFile, `${address.port}\n`);
server.printUrls();
