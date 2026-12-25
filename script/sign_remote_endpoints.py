#!/usr/bin/env python3
"""Sign a OneBoard remote-desktop signaling endpoint manifest (remote-endpoints.json)."""

from __future__ import annotations

import argparse
import base64
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

FORMAT = "oneboard-remote-endpoints-v1"
LABEL_RE = re.compile(r"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$")
FORBIDDEN_SUFFIXES = (
    ".localhost",
    ".local",
    ".internal",
    ".home.arpa",
    ".lan",
    ".invalid",
    ".test",
    ".example",
)


def validate_public_host(raw: str) -> str:
    host = raw.strip().lower()
    if not host or len(host.encode("utf-8")) > 253:
        raise ValueError(f"Invalid public hostname: {raw!r}")
    if host == "localhost" or host.endswith(FORBIDDEN_SUFFIXES):
        raise ValueError(f"Forbidden local/reserved hostname: {raw!r}")
    labels = host.split(".")
    if len(labels) < 2 or not all(LABEL_RE.match(label) for label in labels):
        raise ValueError(f"Invalid hostname labels: {raw!r}")
    if not any("a" <= ch <= "z" for ch in labels[-1]):
        raise ValueError(f"IP addresses are not allowed in endpoint manifest: {raw!r}")
    return host


def resolve_private_key_b64(key_file: str | None, key_env: str | None) -> str:
    if key_env:
        val = os.environ.get(key_env, "").strip()
        if not val:
            raise ValueError(f"Environment variable {key_env} is empty or unset")
        return val
    candidates: list[Path] = []
    if key_file:
        candidates.append(Path(key_file))
    else:
        candidates.append(Path.home() / ".config/oneboard/oneboard-plugin-signing.key")
        candidates.append(Path(__file__).resolve().parent.parent / ".build-work/oneboard-plugin-signing.key")
    for path in candidates:
        if path.is_file():
            return path.read_text(encoding="utf-8").strip()
    raise FileNotFoundError(
        "Missing Ed25519 private key (checked: " + ", ".join(str(p) for p in candidates) + ")"
    )


def sign_and_optionally_verify(payload: bytes, private_key_b64: str, public_key_b64: str | None) -> str:
    raw_key = base64.b64decode(private_key_b64)
    if len(raw_key) != 32:
        raise ValueError("Ed25519 private key must decode to 32 raw bytes")
    try:
        from cryptography.hazmat.primitives.asymmetric.ed25519 import (
            Ed25519PrivateKey,
            Ed25519PublicKey,
        )

        key = Ed25519PrivateKey.from_private_bytes(raw_key)
        sig = key.sign(payload)
        if public_key_b64:
            pub = Ed25519PublicKey.from_public_bytes(base64.b64decode(public_key_b64.strip()))
            pub.verify(sig, payload)
        return base64.b64encode(sig).decode("ascii")
    except ImportError:
        swift_code = (
            "import CryptoKit\n"
            "import Foundation\n"
            "let env = ProcessInfo.processInfo.environment\n"
            "let privData = Data(base64Encoded: env[\"OB_SIGN_KEY\"]!)!\n"
            "let payload = try Data(contentsOf: URL(fileURLWithPath: env[\"OB_PAYLOAD_FILE\"]!))\n"
            "let priv = try Curve25519.Signing.PrivateKey(rawRepresentation: privData)\n"
            "let sig = try priv.signature(for: payload)\n"
            "if let pubB64 = env[\"OB_PUB_KEY\"], !pubB64.isEmpty {\n"
            "    let pubData = Data(base64Encoded: pubB64)!\n"
            "    let pub = try Curve25519.Signing.PublicKey(rawRepresentation: pubData)\n"
            "    guard pub.isValidSignature(sig, for: payload) else { exit(3) }\n"
            "}\n"
            "print(sig.base64EncodedString())\n"
        )
        with tempfile.TemporaryDirectory(prefix="oneboard-ep-sign-") as tmp:
            tmp_dir = Path(tmp)
            payload_file = tmp_dir / "payload.txt"
            payload_file.write_bytes(payload)
            src = tmp_dir / "sign.swift"
            src.write_text(swift_code, encoding="utf-8")
            bin_path = tmp_dir / "sign"
            cmd = ["xcrun", "swiftc", "-O"]
            sdk_26 = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
            if sdk_26.is_dir():
                cmd.extend(["-sdk", str(sdk_26)])
            cmd.extend([str(src), "-o", str(bin_path)])
            subprocess.run(cmd, check=True, capture_output=True, text=True)
            env = dict(os.environ)
            env["OB_SIGN_KEY"] = private_key_b64
            env["OB_PAYLOAD_FILE"] = str(payload_file)
            env["OB_PUB_KEY"] = (public_key_b64 or "").strip()
            result = subprocess.run([str(bin_path)], env=env, check=True, capture_output=True, text=True)
            return result.stdout.strip()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hosts", required=True, help="Comma-separated public hostnames (1..4)")
    parser.add_argument("--version", required=True, type=int, help="Monotonic integer version (>= 1)")
    parser.add_argument("--issued-at", type=int, default=None, help="Unix timestamp in ms (default: now)")
    parser.add_argument("--output", required=True, help="Output JSON file path")
    parser.add_argument("--private-key-file", default=None, help="Path to base64 raw Ed25519 private key")
    parser.add_argument("--private-key-env", default=None, help="Env var holding base64 raw Ed25519 private key")
    parser.add_argument("--verify-public-key-plist", default=None, help="Info.plist containing OneBoardPluginMarketplacePublicKey")
    args = parser.parse_args()

    if args.version < 1:
        parser.error("--version must be >= 1")
    hosts: list[str] = []
    seen: set[str] = set()
    for part in args.hosts.split(","):
        host = validate_public_host(part)
        if host in seen:
            parser.error(f"Duplicate hostname: {host}")
        seen.add(host)
        hosts.append(host)
    if not (1 <= len(hosts) <= 4):
        parser.error("Expected between 1 and 4 unique hostnames")

    issued_at = args.issued_at if args.issued_at is not None else int(time.time() * 1000)
    if issued_at <= 0:
        parser.error("--issued-at must be > 0")

    pub_b64: str | None = None
    if args.verify_public_key_plist:
        plist_data = plistlib.loads(Path(args.verify_public_key_plist).read_bytes())
        pub_b64 = str(plist_data["OneBoardPluginMarketplacePublicKey"]).strip()

    priv_b64 = resolve_private_key_b64(args.private_key_file, args.private_key_env)
    canonical = "\n".join([FORMAT, str(args.version), str(issued_at), ",".join(hosts)]).encode("utf-8")
    signature = sign_and_optionally_verify(canonical, priv_b64, pub_b64)

    manifest = {
        "format": FORMAT,
        "version": args.version,
        "issuedAt": issued_at,
        "hosts": hosts,
        "signature": signature,
    }
    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Signed remote-endpoints manifest v{args.version} ({', '.join(hosts)}) -> {output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
