import { copyFile, mkdir, readFile, writeFile } from "node:fs/promises";
import { createHash } from "node:crypto";
import { fileURLToPath } from "node:url";
import { resolve } from "node:path";

const root = fileURLToPath(new URL("../../../", import.meta.url));
const invitationOnly = process.argv.includes("--invitation-only");
const output = resolve(root, ".build-work/remote", invitationOnly ? "WorkerInvitation" : "Worker");
const wasmPath = process.env.ONEBOARD_REMOTE_WASM || resolve(root, "CoreRust/target/wasm32-unknown-unknown/release/oneboard_remote.wasm");

let binary;
if (!invitationOnly) {
  binary = await readFile(wasmPath);
  const { instance } = await WebAssembly.instantiate(binary);
  const api = instance.exports;
  if (api.ob_remote_abi_version?.() !== 1 || typeof api.ob_remote_budget_v1 !== "function") {
    throw new Error("Unsupported remote policy ABI");
  }
}

await mkdir(output, { recursive: true });
const modules = ["worker.mjs", "service.mjs", "account.mjs", "relay.mjs", "turn.mjs", "protocol.mjs", "wrangler.jsonc"];
for (const name of modules) await copyFile(new URL(name, import.meta.url), resolve(output, name));
if (invitationOnly) {
  await copyFile(new URL("policy.mjs", import.meta.url), resolve(output, "policy.mjs"));
  const digest = createHash("sha256");
  for (const file of [...modules.filter(name => name.endsWith(".mjs")), "policy.mjs"]) {
    const data = await readFile(resolve(output, file));
    digest.update(file + "\0" + data.length + "\0");
    digest.update(data);
  }
  // Pin this digest in the signed app configuration. Never trust a writable file to authorize itself.
  await writeFile(resolve(output, "template.sha256"), digest.digest("hex") + "\n");
} else {
  await writeFile(resolve(output, "oneboard_remote.wasm"), binary);
  await writeFile(resolve(output, "policy.mjs"), [
    'import wasm from "./oneboard_remote.wasm";',
    'const api = new WebAssembly.Instance(wasm).exports;',
    'export const budget = api.ob_remote_abi_version?.() === 1 ? api.ob_remote_budget_v1 : undefined;',
    ''
  ].join("\n"));
}
