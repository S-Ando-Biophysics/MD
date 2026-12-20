#!/usr/bin/env bash
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/SETTINGS/AMBER-PMEMD/pmemd_common.sh"

ROOT="$SCRIPT_DIR/02_RUN_AMBER"
RUN_DIR="$ROOT/04_MD"
case "${1:-}" in
    "") prepare_only=false ;;
    --prepare-only) prepare_only=true ;;
    *) echo "Usage: bash AMBER_02_PMEMD.sh [--prepare-only]" >&2; exit 1 ;;
esac
[[ $# -le 1 ]] || exit 1

if [[ ! -e "$ROOT" ]]; then
    [[ -s "$SCRIPT_DIR/01_SETUP/leap.prmtop" && -s "$SCRIPT_DIR/01_SETUP/leap.inpcrd" ]] || {
        echo "LEaP topology/coordinates not found in 01_SETUP." >&2; exit 1;
    }
    mkdir "$ROOT"
    prepare_equilibration "$ROOT"
    prepare_production "$RUN_DIR" conventional "$ROOT/03_NPT/06_FREE/md.ncrst"
elif [[ ! -f "$RUN_DIR/SETUP_COMPLETE" ]]; then
    echo "Incomplete preparation. Preserve the old directory and rerun setup." >&2
    exit 1
fi

if "$prepare_only"; then
    echo "Preparation finished; no production MD started."
    exit 0
fi
start_production "$RUN_DIR" conventional AMBER_02_PMEMD_RESTART.sh
