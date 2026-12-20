export class ServiceError extends Error {
  constructor(status, code) {
    super(code);
    this.status = status;
  }
}

export function ensure(valid, status = 400, code = "INVALID_REQUEST") {
  if (!valid) throw new ServiceError(status, code);
}

export function json(body, status = 200) {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" } });
}

// No diagnostics or provider responses are allowed across the public boundary.
export function failure(error) {
  return error instanceof ServiceError ? json({ error: error.message }, error.status) : json({ error: "SERVICE_UNAVAILABLE" }, 503);
}

export const id = value => typeof value === "string" && /^[a-zA-Z0-9_-]{16,64}$/.test(value);
export const integer = value => Number.isSafeInteger(value) && value >= 0;
export const utf8 = value => new TextEncoder().encode(value);
export const token = () => encode(crypto.getRandomValues(new Uint8Array(32)));

export function encode(bytes) {
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

export function decode(value, size) {
  ensure(typeof value === "string" && /^[a-zA-Z0-9_-]+$/.test(value) && value.length === Math.ceil(size * 4 / 3));
  const bytes = Uint8Array.from(atob(value.replaceAll("-", "+").replaceAll("_", "/")), c => c.charCodeAt(0));
  ensure(bytes.length === size && encode(bytes) === value);
  return bytes;
}

export async function digest(value) {
  return encode(new Uint8Array(await crypto.subtle.digest("SHA-256", utf8(value))));
}

export async function verify(publicKey, proof, fields) {
  try {
    const key = await crypto.subtle.importKey("raw", decode(publicKey, 32), "Ed25519", false, ["verify"]);
    return await crypto.subtle.verify("Ed25519", key, decode(proof, 64), utf8(fields.join("\n")));
  } catch {
    return false;
  }
}

export function parseObject(text) {
  let object;
  try { object = JSON.parse(text); } catch { throw new ServiceError(400, "INVALID_JSON"); }
  ensure(object && typeof object === "object" && !Array.isArray(object));
  return object;
}

export async function readBody(message, limit = 8192) {
  ensure(message.body && Number(message.headers.get("content-length")) <= limit, 413, "INVALID_SIZE");
  const reader = message.body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let size = 0;
  let text = "";
  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      size += value.byteLength;
      ensure(size <= limit, 413, "INVALID_SIZE");
      text += decoder.decode(value, { stream: true });
    }
    return parseObject(text + decoder.decode());
  } catch (error) {
    await reader.cancel().catch(() => {});
    throw error instanceof ServiceError ? error : new ServiceError(400, "INVALID_BODY");
  }
}
