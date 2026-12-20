#!/usr/bin/env bash
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/SETTINGS/AMBER-PMEMD/pmemd_common.sh"

[[ $# -eq 0 ]] || { echo "Usage: bash GaMD_02_PMEMD_RESTART.sh" >&2; exit 1; }
RUN_DIR="$SCRIPT_DIR/02_RUN_GaMD/05_GaMD"
[[ -f "$RUN_DIR/SETUP_COMPLETE" && -s "$RUN_DIR/gamd-restart.dat" ]] || {
    echo "Run GaMD_02_PMEMD.sh first; GaMD preparation must finish." >&2
    exit 1
}
run_production "$RUN_DIR" gamd
