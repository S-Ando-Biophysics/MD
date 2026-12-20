#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SETTINGS_DIR="$SCRIPT_DIR/SETTINGS/GROMACS"
cd "$SCRIPT_DIR"

METHOD="${MD_METHOD:-GROMACS}"
case "${1:-}" in
  "") PREPARE_ONLY=false ;;
  --prepare-only) PREPARE_ONLY=true ;;
  *) echo "Usage: bash GROMACS_03_GMX.sh [--prepare-only]" >&2; exit 1 ;;
esac
[[ $# -le 1 ]] || exit 1
[[ "$METHOD" == GROMACS || ( "$METHOD" == T-REMD && "$PREPARE_ONLY" == true ) ]] || {
  echo "Use T-REMD_03_GMX-MPI.sh for T-REMD production." >&2; exit 1;
}

RUN_ROOT="02_RUN_${METHOD}"

if [[ -e "$RUN_ROOT" ]]; then
  [[ -f "$RUN_ROOT/EQUIL_COMPLETE" ]] || {
    echo "Incomplete preparation in $RUN_ROOT. Preserve it and start in a fresh directory." >&2; exit 1;
  }
else
  [[ -s 01_SETUP/leap.amb2gmx/leap_GMX.top && -s 01_SETUP/leap.amb2gmx/leap_GMX.gro ]] || {
    echo "ACPYPE topology/coordinates not found in 01_SETUP/leap.amb2gmx." >&2; exit 1;
  }
  mkdir "$RUN_ROOT"
fi

TOP_DIR="$RUN_ROOT/00_TOPOLOGY"
TOP_NAME="leap_GMX_posres.top"

EM_POSRES_DIR="$RUN_ROOT/01_EM/01_POSRES1000"
EM_FREE_DIR="$RUN_ROOT/01_EM/02_FREE"

NVT_POSRES_DIR="$RUN_ROOT/02_NVT/01_POSRES1000"

NPT_1000_DIR="$RUN_ROOT/03_NPT/01_POSRES1000"
NPT_500_DIR="$RUN_ROOT/03_NPT/02_POSRES500"
NPT_100_DIR="$RUN_ROOT/03_NPT/03_POSRES100"
NPT_50_DIR="$RUN_ROOT/03_NPT/04_POSRES50"
NPT_FREE_DIR="$RUN_ROOT/03_NPT/05_FREE"

MD_DIR="$RUN_ROOT/04_MD"

copy_topology() {
  local destination="$1"

  cp "$TOP_DIR/$TOP_NAME" "$destination/"
  cp "$TOP_DIR/posres_1000.itp" "$destination/"
  cp "$TOP_DIR/posres_500.itp" "$destination/"
  cp "$TOP_DIR/posres_100.itp" "$destination/"
  cp "$TOP_DIR/posres_50.itp" "$destination/"
}

if [[ ! -f "$RUN_ROOT/EQUIL_COMPLETE" ]]; then
mkdir -p "$EM_POSRES_DIR"
mkdir -p "$EM_FREE_DIR"
mkdir -p "$NVT_POSRES_DIR"
mkdir -p "$NPT_1000_DIR"
mkdir -p "$NPT_500_DIR"
mkdir -p "$NPT_100_DIR"
mkdir -p "$NPT_50_DIR"
mkdir -p "$NPT_FREE_DIR"

bash "$SETTINGS_DIR/prepare_posres.sh" "$RUN_ROOT"


echo
echo "========================================"
echo " Step 1/4 : Energy minimization "
echo "========================================"
echo

echo "----------------------------------------"
echo " EM 1/2 : POSRES 1000 "
echo "----------------------------------------"
echo

copy_topology "$EM_POSRES_DIR"
cp "$TOP_DIR/leap_GMX.gro" "$EM_POSRES_DIR/"
cp "$SETTINGS_DIR/em_posres1000.mdp" "$EM_POSRES_DIR/"

(
  cd "$EM_POSRES_DIR"
  gmx grompp -f em_posres1000.mdp -c leap_GMX.gro -r leap_GMX.gro -p "$TOP_NAME" -o em_posres1000.tpr
  gmx mdrun -v -deffnm em_posres1000
)

echo
echo "----------------------------------------"
echo " EM 2/2 : FREE "
echo "----------------------------------------"
echo

copy_topology "$EM_FREE_DIR"
cp "$EM_POSRES_DIR/em_posres1000.gro" "$EM_FREE_DIR/"
cp "$SETTINGS_DIR/em_free.mdp" "$EM_FREE_DIR/"

(
  cd "$EM_FREE_DIR"
  gmx grompp -f em_free.mdp -c em_posres1000.gro -p "$TOP_NAME" -o em_free.tpr
  gmx mdrun -v -deffnm em_free
)

REFERENCE_STRUCTURE="$EM_FREE_DIR/em_free.gro"

echo
echo "========================================"
echo " Step 2/4 : NVT equilibration "
echo "========================================"
echo

echo "----------------------------------------"
echo " NVT : POSRES 1000 "
echo "----------------------------------------"
echo

copy_topology "$NVT_POSRES_DIR"
cp "$REFERENCE_STRUCTURE" "$NVT_POSRES_DIR/start.gro"
cp "$REFERENCE_STRUCTURE" "$NVT_POSRES_DIR/reference.gro"
cp "$SETTINGS_DIR/nvt_posres1000.mdp" "$NVT_POSRES_DIR/"

(
  cd "$NVT_POSRES_DIR"
  gmx grompp -f nvt_posres1000.mdp -c start.gro -r reference.gro -p "$TOP_NAME" -o nvt_posres1000.tpr
  gmx mdrun -v -deffnm nvt_posres1000
)

run_restrained_npt() {
  local stage_directory="$1"
  local mdp_file="$2"
  local input_gro="$3"
  local input_cpt="$4"
  local output_name="$5"

  copy_topology "$stage_directory"

  cp "$input_gro" "$stage_directory/start.gro"
  cp "$input_cpt" "$stage_directory/start.cpt"
  cp "$REFERENCE_STRUCTURE" "$stage_directory/reference.gro"
  cp "$mdp_file" "$stage_directory/"

  (
    cd "$stage_directory"
    gmx grompp -f "$(basename "$mdp_file")" -c start.gro -r reference.gro -t start.cpt -p "$TOP_NAME" -o "${output_name}.tpr"
    gmx mdrun -v -deffnm "$output_name"
  )
}

echo
echo "========================================"
echo " Step 3/4 : NPT equilibration "
echo "========================================"
echo

echo "----------------------------------------"
echo " NPT 1/5 : POSRES 1000 "
echo "----------------------------------------"
echo

run_restrained_npt "$NPT_1000_DIR" "$SETTINGS_DIR/npt_posres1000.mdp" "$NVT_POSRES_DIR/nvt_posres1000.gro" "$NVT_POSRES_DIR/nvt_posres1000.cpt" "npt_posres1000"

echo
echo "----------------------------------------"
echo " NPT 2/5 : POSRES 500 "
echo "----------------------------------------"
echo

run_restrained_npt "$NPT_500_DIR" "$SETTINGS_DIR/npt_posres500.mdp" "$NPT_1000_DIR/npt_posres1000.gro" "$NPT_1000_DIR/npt_posres1000.cpt" "npt_posres500"

echo
echo "----------------------------------------"
echo " NPT 3/5 : POSRES 100 "
echo "----------------------------------------"
echo

run_restrained_npt "$NPT_100_DIR" "$SETTINGS_DIR/npt_posres100.mdp" "$NPT_500_DIR/npt_posres500.gro" "$NPT_500_DIR/npt_posres500.cpt" "npt_posres100"

echo
echo "----------------------------------------"
echo " NPT 4/5 : POSRES 50 "
echo "----------------------------------------"
echo

run_restrained_npt "$NPT_50_DIR" "$SETTINGS_DIR/npt_posres50.mdp" "$NPT_100_DIR/npt_posres100.gro" "$NPT_100_DIR/npt_posres100.cpt" "npt_posres50"

echo
echo "----------------------------------------"
echo " NPT 5/5 : FREE "
echo "----------------------------------------"
echo

copy_topology "$NPT_FREE_DIR"
cp "$NPT_50_DIR/npt_posres50.gro" "$NPT_FREE_DIR/start.gro"
cp "$NPT_50_DIR/npt_posres50.cpt" "$NPT_FREE_DIR/start.cpt"
cp "$SETTINGS_DIR/npt_free.mdp" "$NPT_FREE_DIR/"

(
  cd "$NPT_FREE_DIR"
  gmx grompp -f npt_free.mdp -c start.gro -t start.cpt -p "$TOP_NAME" -o npt_free.tpr
  gmx mdrun -v -deffnm npt_free
)

touch "$RUN_ROOT/EQUIL_COMPLETE"
fi

if "$PREPARE_ONLY"; then
  echo "EM/NVT/NPT preparation complete. No production MD started."
  exit 0
fi

if [[ -e "$MD_DIR" ]]; then
  echo "Production directory exists. Use GROMACS_03_GMX_RESTART.sh if a valid checkpoint is present." >&2
  exit 1
fi
mkdir "$MD_DIR"

echo
echo "========================================"
echo " Step 4/4 : Production MD "
echo "========================================"
echo

copy_topology "$MD_DIR"
cp "$NPT_FREE_DIR/npt_free.gro" "$MD_DIR/start.gro"
cp "$NPT_FREE_DIR/npt_free.cpt" "$MD_DIR/start.cpt"
cp "$SETTINGS_DIR/md.mdp" "$MD_DIR/"

(
  cd "$MD_DIR"
  gmx grompp -f md.mdp -c start.gro -t start.cpt -p "$TOP_NAME" -o md.tpr
  gmx mdrun -v -deffnm md -nb auto -nbfe auto -pme auto -pmefft auto -bonded auto -update auto -cpi md.cpt
)

echo
echo "========================================"
echo " Finished "
echo "========================================"
echo
