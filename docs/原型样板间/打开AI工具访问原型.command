#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
exec nice -n 10 bash docs/原型样板间/run-preview.sh --workspace --access "${1:-off}" "${@:2}"
