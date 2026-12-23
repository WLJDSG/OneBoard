#!/bin/bash
# Safe helper to stage and deploy your own invitation-only Cloudflare Worker.
# Uses RELAY_POLICY=disabled (no TURN relay, no credit card required).
set -euo pipefail

account_id=""
owner_device_id=""
owner_public_key=""
worker_name="oneboard-remote"
dry_run=0

usage() {
  cat <<'EOF'
用法：
  bash Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/deploy-personal.sh \
    --account-id <32位小写十六进制> \
    --owner-device-id <32位小写十六进制> \
    --owner-public-key <43位base64url公钥> \
    [--name oneboard-remote] \
    [--dry-run]

说明：
  - 仅部署加密邀请信令 Worker（RELAY_POLICY=disabled），不包含 TURN 中继。
  - --dry-run 只在本地校验与组装文件，不联系 Cloudflare。
  - 正式部署需你本人在终端执行，并按 npx wrangler 提示登录自己的免费 Cloudflare 账号。
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --account-id) account_id="${2:-}"; shift 2 ;;
    --owner-device-id) owner_device_id="${2:-}"; shift 2 ;;
    --owner-public-key) owner_public_key="${2:-}"; shift 2 ;;
    --name) worker_name="${2:-}"; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数：$1" >&2; usage >&2; exit 2 ;;
  esac
done

if ! [[ "$account_id" =~ ^[a-f0-9]{32}$ ]]; then
  echo "无效的 --account-id（需要 32 位小写十六进制）。" >&2
  exit 2
fi
if ! [[ "$owner_device_id" =~ ^[a-f0-9]{32}$ ]]; then
  echo "无效的 --owner-device-id（需要 32 位小写十六进制）。" >&2
  exit 2
fi
if ! [[ "$owner_public_key" =~ ^[A-Za-z0-9_-]{43}$ ]]; then
  echo "无效的 --owner-public-key（需要 43 位无填充 base64url 编码的 Ed25519 公钥）。" >&2
  exit 2
fi
if ! [[ "$worker_name" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; then
  echo "无效的 --name（仅允许小写字母、数字和连字符，长度 1-63）。" >&2
  exit 2
fi

dir="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$dir/../../.." && pwd)"
staged="$repo/.build-work/remote/WorkerInvitation"

node "$dir/stage.mjs" --invitation-only

work="$(mktemp -d "${TMPDIR:-/tmp}/oneboard-worker-deploy.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT

for file in worker.mjs wrangler.jsonc account.mjs service.mjs protocol.mjs policy.mjs relay.mjs turn.mjs; do
  if [[ ! -f "$staged/$file" ]]; then
    echo "缺少已暂存文件：$staged/$file" >&2
    exit 1
  fi
  cp "$staged/$file" "$work/$file"
done

python3 - "$work/wrangler.jsonc" "$worker_name" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
name = sys.argv[2]
data = json.loads(path.read_text(encoding="utf-8"))
data["name"] = name
data.setdefault("vars", {})["RELAY_POLICY"] = "disabled"
path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
PY

if [[ "$dry_run" -eq 1 ]]; then
  echo "DRY-RUN 校验通过：Worker 名称=${worker_name}，文件数=8，RELAY_POLICY=disabled。"
  echo "正式部署命令预览（将在本机终端执行，未联系 Cloudflare）："
  echo "  npx wrangler deploy --var ACCOUNT_ID:<已校验> --var OWNER_DEVICE_ID:<已校验> --var OWNER_PUBLIC_KEY:<已校验> --var RELAY_POLICY:disabled"
  exit 0
fi

cd "$work"
echo "正在部署邀请 Worker：${worker_name}（RELAY_POLICY=disabled）..."
npx wrangler deploy \
  --var "ACCOUNT_ID:$account_id" \
  --var "OWNER_DEVICE_ID:$owner_device_id" \
  --var "OWNER_PUBLIC_KEY:$owner_public_key" \
  --var "RELAY_POLICY:disabled"

echo
echo "部署完成！请将上方输出的 https://<名称>.<子域>.workers.dev 地址粘贴到："
echo "  OneBoard 远程桌面 → 设置 → 高级设置 → Cloudflare 邀请 → 验证并绑定"
