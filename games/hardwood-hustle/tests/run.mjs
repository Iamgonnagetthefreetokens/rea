// Offline checks for Hardwood Hustle, runnable without Roblox Studio:
//  1. every .luau file under src/ must compile with the real Luau compiler;
//  2. the pure shared modules (Config, Geometry, ShotModel, Roster) are
//     bundled with tests/spec.luau and executed.
import { readFileSync, readdirSync, statSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { LuauState } from "luau-web";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");

function walk(dir) {
  return readdirSync(dir).flatMap((name) => {
    const full = join(dir, name);
    return statSync(full).isDirectory() ? walk(full) : full.endsWith(".luau") ? [full] : [];
  });
}

let failures = 0;
const state = await LuauState.createAsync({});

for (const file of walk(join(root, "src"))) {
  const result = state.loadstring(readFileSync(file, "utf8"), relative(root, file), false);
  if (typeof result === "string") {
    failures++;
    console.error(`COMPILE FAIL ${relative(root, file)}: ${result}`);
  } else {
    console.log(`compiled  ${relative(root, file)}`);
  }
}

// Bundle pure modules. `export type` is only legal at chunk top level, so the
// keyword is dropped when a module is wrapped in a function for the bundle.
const shared = ["Config", "Geometry", "ShotModel", "Roster"];
const prelude = `
local __modules = {}
Color3 = { fromRGB = function(r, g, b) return { r = r, g = g, b = b } end }
script = { Parent = setmetatable({}, { __index = function(_, k) return k end }) }
function require(name) return assert(__modules[name], "missing module " .. tostring(name)) end
`;
const bundle = [prelude];
for (const name of shared) {
  const src = readFileSync(join(root, "src/shared", `${name}.luau`), "utf8")
    .replace(/^--!strict\s*$/m, "")
    .replace(/^export type/gm, "type");
  bundle.push(`__modules[${JSON.stringify(name)}] = (function()\n${src}\nend)()`);
}
bundle.push(readFileSync(join(root, "tests/spec.luau"), "utf8"));

const output = [];
const runner = await LuauState.createAsync({
  emit: (line) => {
    output.push(String(line));
  },
});
try {
  const fn = runner.loadstring(bundle.join("\n"), "spec-bundle", true);
  // luau-web resolves to the array of Luau return values.
  const [failed] = await fn();
  for (const line of output) console.log(line);
  if (typeof failed !== "number") {
    failures++;
    console.error("SPEC ERROR: spec did not return a failure count");
  } else {
    failures += failed;
  }
} catch (err) {
  for (const line of output) console.log(line);
  failures++;
  console.error(`SPEC ERROR: ${err?.message ?? err}`);
}

if (failures > 0) {
  console.error(`\n${failures} failure(s)`);
  process.exit(1);
}
console.log("\nall checks passed");
