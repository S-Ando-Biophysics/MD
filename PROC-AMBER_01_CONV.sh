#!/usr/bin/env bash
set -euo pipefail

# ------------------------------------------------------------
# Settings (edit before running)
# ------------------------------------------------------------
MD_ENGINE="GROMACS"  # GROMACS or PMEMD
PMEMD_MODE="MD"      # MD or GaMD; used only when MD_ENGINE=PMEMD
FIT_RES="1-○○"       # Amber residue numbers/ranges, e.g. 1-19

# ------------------------------------------------------------
# Paths and checks
# ------------------------------------------------------------
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROC_DIR="$SCRIPT_DIR/03_PROC-AMBER"

[[ "$FIT_RES" =~ ^[0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*$ ]] || {
    echo "Edit FIT_RES with Amber residue numbers/ranges (e.g. 1-19 or 1-4,8-19)." >&2
    exit 1
}

case "$MD_ENGINE" in
    GROMACS)
        TOP="$SCRIPT_DIR/01_SETUP/leap.prmtop"
        source "$SCRIPT_DIR/SETTINGS/GROMACS/trajectory_paths.sh"
        gromacs_trajectory_paths "$SCRIPT_DIR"
        TRAJECTORY="$XTC"
        [[ -s "$TOP" && -s "$TRAJECTORY" ]] || { echo "GROMACS topology or trajectory not found." >&2; exit 1; }
        ;;
    PMEMD)
        case "$PMEMD_MODE" in
            MD) RUN_DIR="$SCRIPT_DIR/02_RUN_AMBER/04_MD" ;;
            GaMD) RUN_DIR="$SCRIPT_DIR/02_RUN_GaMD/05_GaMD" ;;
            *) echo "PMEMD_MODE must be MD or GaMD." >&2; exit 1 ;;
        esac
        TOP="$RUN_DIR/leap.prmtop"
        [[ -f "$RUN_DIR/SETUP_COMPLETE" && -s "$TOP" ]] || { echo "PMEMD production setup not found." >&2; exit 1; }
        ;;
    *) echo "MD_ENGINE must be GROMACS or PMEMD." >&2; exit 1 ;;
esac
if [[ -e "$PROC_DIR" ]]; then
    echo "Preserve/rename existing 03_PROC-AMBER before processing another trajectory." >&2
    exit 1
fi

mkdir "$PROC_DIR"
cp "$TOP" "$PROC_DIR/leap.prmtop"

# ------------------------------------------------------------
# Select production trajectory(s)
# ------------------------------------------------------------
if [[ "$MD_ENGINE" == GROMACS ]]; then
    cp "$TRAJECTORY" "$PROC_DIR/md.xtc"
    printf '%s\n' 'trajin md.xtc' > "$PROC_DIR/trajin.in"
    printf '%s\n' "$TRAJECTORY" > "$PROC_DIR/source_run.txt"
else
    python3 "$SCRIPT_DIR/SETTINGS/AMBER-PMEMD/pmemd_trajin_plan.py" "$RUN_DIR" "$PROC_DIR"
    printf '%s\n' "$RUN_DIR" > "$PROC_DIR/source_run.txt"
fi

# ------------------------------------------------------------
# Process trajectory with AmberTools CPPTRAJ
# ------------------------------------------------------------
(
    cd "$PROC_DIR"
    {
        echo "parm leap.prmtop"
        cat trajin.in
        # Preserve the existing GROMACS-to-AmberTools imaging procedure.
        if [[ "$MD_ENGINE" == GROMACS ]]; then
            echo "unwrap :${FIT_RES}"
            echo "center :${FIT_RES} mass origin"
        fi
        echo "autoimage"
        cat <<INPUT
rms first :${FIT_RES}&!@H= out rmsd_target.dat
strip :WAT,SOL,HOH,TIP3,OPC,Na+,NA+,NA,K+,K,Cl-,CL-,CL,MG,MG2+,CA2+,ZN2+
trajout md_fit_target.nc netcdf
trajout md_fit_target.xtc xtc
trajout md_target.pdb pdb onlyframes 1
run
quit
INPUT
    } > trajfit.in
    stdbuf -oL -eL cpptraj -i trajfit.in 2>&1 | tee cpptraj.out
    [[ -s md_fit_target.nc && -s md_fit_target.xtc && -s md_target.pdb ]]
)

echo "Conversion complete. Run bash PROC-AMBER_02_INDEX.sh next."
