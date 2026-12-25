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
