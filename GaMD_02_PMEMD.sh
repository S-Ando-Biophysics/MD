#!/usr/bin/env bash
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/SETTINGS/AMBER-PMEMD/pmemd_common.sh"

ROOT="$SCRIPT_DIR/02_RUN_GaMD"
GAMD_EQUIL="$ROOT/04_GaMD_EQUIL"
RUN_DIR="$ROOT/05_GaMD"
case "${1:-}" in
    "") prepare_only=false ;;
    --prepare-only) prepare_only=true ;;
    --export-stages)
        [[ $# -eq 1 ]] || exit 1
        python3 "$SETTINGS_DIR/gamd_export_stages.py" "$ROOT"
        exit 0
        ;;
    *) echo "Usage: bash GaMD_02_PMEMD.sh [--prepare-only|--export-stages]" >&2; exit 1 ;;
esac
[[ $# -le 1 ]] || exit 1

# GaMD is independent of conventional MD, including its equilibration.
if [[ ! -e "$ROOT" ]]; then
    [[ -s "$SCRIPT_DIR/01_SETUP/leap.prmtop" && -s "$SCRIPT_DIR/01_SETUP/leap.inpcrd" ]] || {
        echo "LEaP topology/coordinates not found in 01_SETUP." >&2; exit 1;
    }
    mkdir "$ROOT"
    python3 "$SETTINGS_DIR/gamd_export_stages.py" --check-settings "$SETTINGS_DIR/GaMD_equil.in"
    # Use the stage-specific engines configured in pmemd_common.sh.
    prepare_equilibration "$ROOT" gamd

    echo "Step 4: GaMD statistics and adaptive boost equilibration ($PMEMD_GAMD_EQUIL)"
    mkdir "$GAMD_EQUIL"
    CHECKPOINT="$ROOT/03_NPT/06_FREE/md.ncrst"
    printf '%s\n' "$CHECKPOINT" > "$GAMD_EQUIL/source_checkpoint.txt"
    cp "$SETTINGS_DIR/GaMD_equil.in" "$GAMD_EQUIL/input.in"
    (
        cd "$GAMD_EQUIL"
        python3 "$SETTINGS_DIR/pmemd_progress.py" --label "GaMD statistics / adaptive boost equilibration" -- \
            "$PMEMD_GAMD_EQUIL" -O -i input.in -p "$TOP" -c "$CHECKPOINT" \
            -o md.out -r md.ncrst -x md.nc -inf md.info -gamd gamd.log
    )
    [[ -s "$GAMD_EQUIL/md.ncrst" && -s "$GAMD_EQUIL/gamd-restart.dat" ]]
    touch "$GAMD_EQUIL/COMPLETE"
    export_pdb "$TOP" "$GAMD_EQUIL/md.ncrst" "$GAMD_EQUIL/md.pdb"
    prepare_production "$RUN_DIR" gamd "$GAMD_EQUIL/md.ncrst" "$GAMD_EQUIL/gamd-restart.dat"
elif [[ ! -f "$RUN_DIR/SETUP_COMPLETE" ]]; then
    echo "Incomplete or previous-version GaMD preparation. Preserve the old directory and start a fresh GaMD setup." >&2
    exit 1
fi

# Split only the finished trajectory; PMEMD ran all four phases continuously.
echo "Exporting GaMD preparation phases"
python3 "$SETTINGS_DIR/gamd_export_stages.py" "$ROOT"

if "$prepare_only"; then
    echo "GaMD preparation finished. Check boost statistics before production."
    exit 0
fi
echo "Starting fixed-boost GaMD production."
start_production "$RUN_DIR" gamd GaMD_02_PMEMD_RESTART.sh
