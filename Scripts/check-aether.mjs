// Compare release pins without modifying either checkout or resolving packages.
import { readFile } from "node:fs/promises";

const lock = "project.xcworkspace/xcshareddata/swiftpm/Package.resolved";
const project = new URL("../Astrid.xcodeproj/", import.meta.url);
const astrid = JSON.parse(await readFile(new URL(lock, project), "utf8"));
const pbx = await readFile(new URL("project.pbxproj", project), "utf8");
const upstream = process.argv[2] ?? "https://raw.githubusercontent.com/Silo-Server/silo-apple/HEAD";
const path = upstream + "/iosApp/Silo.xcodeproj/" + lock;

async function applePins() {
  if (!path.startsWith("https://")) return JSON.parse(await readFile(path, "utf8"));
  const response = await fetch(path, { signal: AbortSignal.timeout(15000) });
  if (!response.ok) throw new Error(`Cannot read Silo Apple package pins (HTTP ${response.status})`);
  return response.json();
}

const apple = await applePins();
for (const id of ["aetherengine", "ffmpegbuild"]) {
  const pin = (file) => file.pins.find((p) => p.identity === id);
  const ours = pin(astrid);
  const theirs = pin(apple);
  if (!ours?.state.revision || !theirs?.state.revision) throw new Error(`Missing ${id} pin`);
  console.log(`${id}  Astrid ${ours.state.revision}  Silo Apple ${theirs.state.revision}`);
  if (ours.location !== theirs.location || ours.state.revision !== theirs.state.revision ||
      (id === "aetherengine" && !pbx.includes("revision = " + ours.state.revision + ";"))) {
    console.error(`Review ${id} before updating Astrid. See PLAYBACK.md §19.`);
    process.exitCode = 1;
  }
}
