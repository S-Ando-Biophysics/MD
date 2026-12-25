#!/usr/bin/env bash
set -euo pipefail

SETTINGS_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_DIR="$(cd -- "$SETTINGS_DIR/../.." && pwd)"
# Conventional AMBER MD (unchanged)
PMEMD="${PMEMD:-pmemd.cuda}"
AMBPDB="${AMBPDB:-ambpdb}"

# GaMD engine settings: choose pmemd (CPU) or pmemd.cuda (GPU).
# Read by both the initial run and restart scripts.
PMEMD_EM="${PMEMD_EM:-pmemd.cuda}"
PMEMD_NVT="${PMEMD_NVT:-pmemd.cuda}"
PMEMD_NPT="${PMEMD_NPT:-pmemd.cuda}"
PMEMD_GAMD_EQUIL="${PMEMD_GAMD_EQUIL:-pmemd.cuda}"
PMEMD_GAMD_PROD="${PMEMD_GAMD_PROD:-pmemd.cuda}"

# Export a visualization copy; a conversion failure must not invalidate MD.
export_pdb() {
    local topology="$1" restart="$2" pdb="$3"
    local temporary
    if ! temporary=$(mktemp "${pdb}.tmp.XXXXXX"); then
        echo "Warning: cannot create temporary PDB for $pdb" >&2
        return 0
    fi
    if "$AMBPDB" -p "$topology" -c "$restart" > "$temporary" &&
       grep -qE '^(ATOM  |HETATM)' "$temporary" &&
       mv -f -- "$temporary" "$pdb"; then
        echo "PDB saved: $pdb"
    else
        rm -f -- "$temporary"
        echo "Warning: PDB conversion failed for $restart; restart file retained." >&2
    fi
    return 0
}

run_stage() {
    local directory="$1" input="$2" coordinates="$3" reference="${4:-}"
    local -a args=()
    local label
    local engine="${5:-${PMEMD_EQUIL:-$PMEMD}}"
    label="$(basename "$(dirname "$directory")") / $(basename "$directory")"
    echo "Engine: $engine"
    mkdir -p "$directory"
    if [[ -n "$reference" ]]; then
        args=(-ref "$reference")
    fi
    cp "$SETTINGS_DIR/$input" "$directory/input.in"
    (
        cd "$directory"
        python3 "$SETTINGS_DIR/pmemd_progress.py" --label "$label" -- \
            "$engine" -O -i input.in -p "$TOP" -c "$coordinates" \
            -o md.out -r md.ncrst -x md.nc -inf md.info "${args[@]}"
    )
    [[ -s "$directory/md.ncrst" ]]
    touch "$directory/COMPLETE"
    export_pdb "$TOP" "$directory/md.ncrst" "$directory/md.pdb"
}

# Each invocation writes a new segment; previous output is not overwritten.
run_production() {
    local dir="$1" mode="$2"
    local plan number steps checkpoint id segment target offset label
    local engine="$PMEMD"
    if [[ "$mode" == gamd ]]; then engine="$PMEMD_GAMD_PROD"; fi
    local -a args=()
    plan="$(python3 "$SETTINGS_DIR/pmemd_restart_plan.py" "$dir")"
    IFS=$'\t' read -r number steps checkpoint <<< "$plan"
    if [[ "$steps" == 0 ]]; then
        echo "Production target has already been reached."
        return
    fi
    target="$(python3 -c 'import sys; from pathlib import Path; sys.path.insert(0, sys.argv[1]); from pmemd_restart_plan import param; print(param(Path(sys.argv[2]).read_text(), "nstlim", int))' "$SETTINGS_DIR" "$dir/production.in")"
    offset=$((target - steps))
    label="Production $mode"
    if [[ "$mode" == gamd ]]; then label="Production GaMD"; fi
    printf -v id '%04d' "$number"
    segment="$dir/segment_$id"
    mkdir "$segment"
    sed -E "s/^([[:space:]]*nstlim[[:space:]]*=[[:space:]]*)[0-9]+,/\1${steps},/" \
        "$dir/production.in" > "$segment/input.in"
    if [[ "$mode" == gamd ]]; then
        cp "$dir/gamd-restart.dat" "$segment/gamd-restart.dat"
        args=(-gamd gamd.log)
    fi
    printf '%s\n' "$checkpoint" > "$segment/source_checkpoint.txt"
    echo "Segment $id: $steps steps from $checkpoint"
    echo "Engine: $engine"
    (
        cd "$segment"
        python3 "$SETTINGS_DIR/pmemd_progress.py" --label "$label / Segment $id" --target "$target" --offset "$offset" -- \
            "$engine" -O -i input.in -p "$dir/leap.prmtop" -c "$checkpoint" \
            -o md.out -r md.ncrst -x md.nc -inf md.info "${args[@]}"
    )
    touch "$segment/COMPLETE"
    export_pdb "$dir/leap.prmtop" "$segment/md.ncrst" "$segment/md.pdb"
}

# Independent preparation from the LEaP topology and initial coordinates.
prepare_equilibration() {
    local root="$1" mode="${2:-conventional}"
    local em_engine="${PMEMD_EQUIL:-$PMEMD}"
    local nvt_engine="$em_engine" npt_engine="$em_engine"
    if [[ "$mode" == gamd ]]; then
        em_engine="$PMEMD_EM"
        nvt_engine="$PMEMD_NVT"
        npt_engine="$PMEMD_NPT"
    fi
    local top_dir="$root/00_TOPOLOGY"
    local em_posres="$root/01_EM/01_POSRES10"
    local em_free="$root/01_EM/02_FREE"
    local nvt="$root/02_NVT/01_POSRES10"
    local npt="$root/03_NPT"
    local reference

    TOP="$top_dir/leap.prmtop"
    mkdir -p "$top_dir"
    cp "$SCRIPT_DIR/01_SETUP/leap.prmtop" "$TOP"
    cp "$SCRIPT_DIR/01_SETUP/leap.inpcrd" "$top_dir/leap.inpcrd"

    echo "Step 1: Energy minimization"
    run_stage "$em_posres" em_posres10.in "$top_dir/leap.inpcrd" "$top_dir/leap.inpcrd" "$em_engine"
    run_stage "$em_free" em_free.in "$em_posres/md.ncrst" "" "$em_engine"
    reference="$em_free/md.ncrst"

    echo "Step 2: NVT equilibration"
    run_stage "$nvt" nvt_posres10.in "$reference" "$reference" "$nvt_engine"

    echo "Step 3: NPT equilibration"
    run_stage "$npt/01_POSRES10" npt_posres10.in "$nvt/md.ncrst" "$reference" "$npt_engine"
    run_stage "$npt/02_POSRES5" npt_posres5.in "$npt/01_POSRES10/md.ncrst" "$reference" "$npt_engine"
    run_stage "$npt/03_POSRES2.5" npt_posres2.5.in "$npt/02_POSRES5/md.ncrst" "$reference" "$npt_engine"
    run_stage "$npt/04_POSRES1" npt_posres1.in "$npt/03_POSRES2.5/md.ncrst" "$reference" "$npt_engine"
    run_stage "$npt/05_POSRES0.5" npt_posres0.5.in "$npt/04_POSRES1/md.ncrst" "$reference" "$npt_engine"
    run_stage "$npt/06_FREE" npt_free.in "$npt/05_POSRES0.5/md.ncrst" "" "$npt_engine"
}

prepare_production() {
    local directory="$1" mode="$2" coordinate="$3" boost="${4:-}"
    mkdir "$directory"
    cp "$TOP" "$directory/leap.prmtop"
    cp "$coordinate" "$directory/start.ncrst"
    if [[ "$mode" == gamd ]]; then
        cp "$boost" "$directory/gamd-restart.dat"
        cp "$SETTINGS_DIR/GaMD.in" "$directory/production.in"
    else
        cp "$SETTINGS_DIR/md.in" "$directory/production.in"
    fi
    export_pdb "$directory/leap.prmtop" "$directory/start.ncrst" "$directory/start.pdb"
    touch "$directory/SETUP_COMPLETE"
}

# First-run entry point must not silently resume an existing production.
start_production() {
    local directory="$1" mode="$2" restart_script="$3"
    if compgen -G "$directory/segment_*" > /dev/null; then
        echo "Production has already been started. Use: bash $restart_script" >&2
        return 1
    fi
    run_production "$directory" "$mode"
}
