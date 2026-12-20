#!/bin/bash
# Use the same ownership and path checks as XCUITest, with a separate private device set.
set -euo pipefail
if [[ $# -eq 0 ]]; then set -- iphone; fi
exec /usr/bin/python3 -I -B "$(dirname "$0")/test-interactions.py" --smoke "$@"
