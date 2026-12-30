#!/bin/bash
# Test only the designated simulator. Serialize test processes using an OS lock.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .local
exec python3 Scripts/regression.py "$@"
