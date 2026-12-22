#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
exec bash docs/原型样板间/run-preview.sh --workspace "$@"
