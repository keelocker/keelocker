#!/bin/bash
# Local Xcode builds. Release packaging signs the inspected copy inside out.
set -euo pipefail
[[ "${CODE_SIGNING_ALLOWED:-YES}" != NO ]] || exit 0
exec python3 "$(dirname "$0")/distribution.py" sparkle "$1"
