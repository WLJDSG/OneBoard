#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# 两个独立归档携带同一份签名引擎，入口由宿主按清单 ID 选取。
exec bash "$here/../com.oneboard.plugin.local-intelligence/build.sh" "${1:-$here}"
