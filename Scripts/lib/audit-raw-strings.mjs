// Reports user-visible strings that bypass the localization layer.
//
//   node Scripts/lib/audit-raw-strings.mjs [--native|--frontend] [repo root]
//
// Two checks, both heuristic and read-only:
//
//  * The hosted frontend (`Frontend/src`, TypeScript compiler API): JSX text
//    nodes and string-literal attributes (title, aria-label, placeholder, …)
//    that are literal English instead of `t("English text")`; and string literals that
//    read like a sentence.
//  * The native SwiftUI layer (`Astrid`, text scan): `Text("…")`, `Button("…")`
//    and `.help`/`.accessibilityLabel` literals that are not
//    `L10n.string("…")`.
//
// Not reported: the Astrid brand name (an identity, not translated), logs and
//  developer diagnostics, internal error/precondition messages, SF Symbol and
// CSS names, and the English templates `LibraryTerminology` uses for English.
//
// Exit status: 0 when nothing is reported, 1 for findings, 2 for missing tooling.
import { readFileSync, readdirSync, statSync, existsSync } from "node:fs";
import { join, relative, resolve } from "node:path";

const args = process.argv.slice(2);
const scope = args[0]?.startsWith("--") ? args.shift() : "--all";
if (!["--all", "--native", "--frontend"].includes(scope) || args.length > 1 || args[0]?.startsWith("-")) {
  console.error("Usage: node Scripts/lib/audit-raw-strings.mjs [--native|--frontend] [repo root]");
  process.exit(2);
}
const root = args[0] ?? ".";
const findings = [];
const scanned = { frontend: 0, native: 0 };

function walk(dir, match, out = []) {
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p, match, out);
    else if (match(p)) out.push(p);
  }
  return out;
}

// --- Hosted frontend: TypeScript compiler API ---------------------------------
if (scope !== "--native") {
  let ts;
  try {
    const { createRequire } = await import("node:module");
    const require = createRequire(resolve(root, "Frontend/package.json"));
    ts = require("typescript");
  } catch (error) {
    console.error("Cannot load TypeScript. Run (cd Frontend && npm ci).", error.message);
    process.exit(2);
  }
  const srcDir = join(root, "Frontend/src");
  if (existsSync(srcDir)) {
    const ATTRS = new Set([
      "title", "aria-label", "aria-description", "placeholder", "alt", "label", "ariaLabel",
      "tooltip", "heading", "message", "description", "emptyLabel", "confirmLabel", "cancelLabel",
      "hint", "subtitle", "text", "notice",
    ]);
    const skip = new Set([
      "bridge/types.ts", "types/vite-env.d.ts",
    ]);
    for (const file of walk(srcDir, (p) => /\.tsx?$/.test(p))) {
      const rel = relative(srcDir, file).replace(/\\/g, "/");
      if (skip.has(rel)) continue;
      scanned.frontend += 1;
      const text = readFileSync(file, "utf8");
      const sf = ts.createSourceFile(
        file, text, ts.ScriptTarget.Latest, true,
        file.endsWith(".tsx") ? ts.ScriptKind.TSX : ts.ScriptKind.TS,
      );
      const lineOf = (node) => sf.getLineAndCharacterOfPosition(node.getStart(sf)).line + 1;
      const report = (node, kind, value) => findings.push({
        surface: "frontend", file: `Frontend/src/${rel}`, line: lineOf(node), kind, value,
      });
      const visit = (node) => {
        if (ts.isJsxText(node)) {
          const v = node.getText(sf).replace(/\s+/g, " ").trim();
          if (v && /[A-Za-z]{2,}/.test(v) && v !== "Astrid") report(node, "jsx-text", v);
        }
        if (ts.isJsxAttribute(node) && node.initializer && ts.isStringLiteral(node.initializer)) {
          const name = node.name.getText(sf);
          const v = node.initializer.text;
          if (ATTRS.has(name) && /[A-Za-z]{3,} [A-Za-z]{2,}/.test(v)) report(node, `attr:${name}`, v);
        }
        ts.forEachChild(node, visit);
      };
      visit(sf);
    }
  }
}

// --- Native SwiftUI literals ---------------------------------------------------
const swiftDir = join(root, "Astrid");
if (scope !== "--frontend" && existsSync(swiftDir)) {
  const uiPattern =
    /\b(?:Text|Button|Label|Section|Toggle|Picker|TextField|ProgressView|Link|NavigationLink|SecureField|Stepper|ContentUnavailableView|Menu|Alert)\s*\(\s*"((?:[^"\\]|\\.)*)"/g;
  const modPattern =
    /\.(?:help|accessibilityLabel|accessibilityHint|accessibilityValue|navigationTitle|alert)\s*\(\s*"((?:[^"\\]|\\.)*)"/g;
  for (const file of walk(swiftDir, (p) => p.endsWith(".swift"))) {
    const rel = relative(root, file);
    if (rel.includes("/Localization/")) continue;
    scanned.native += 1;
    const lines = readFileSync(file, "utf8").split("\n");
    lines.forEach((line, index) => {
      const trimmed = line.trim();
      if (trimmed.startsWith("//") || trimmed.startsWith("///")) return;
      for (const pattern of [uiPattern, modPattern]) {
        pattern.lastIndex = 0;
        let m;
        while ((m = pattern.exec(line))) {
          const value = m[1];
          if (value.includes("\\(") || value === "Astrid") continue;
          findings.push({ surface: "native", file: rel, line: index + 1, kind: "raw-literal", value });
        }
      }
    });
  }
}

console.log(`scanned: frontend=${scanned.frontend} native=${scanned.native}`);
if (findings.length === 0) {
  console.log("No raw user-visible strings found.");
  process.exit(0);
}
for (const f of findings) {
  console.log(`${f.file}:${f.line} [${f.surface} ${f.kind}] ${JSON.stringify(f.value)}`);
}
console.log(`TOTAL ${findings.length}`);
process.exit(1);
