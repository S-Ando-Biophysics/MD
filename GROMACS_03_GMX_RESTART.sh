#!/usr/bin/env bash
set -euo pipefail

echo
echo "========================================"
echo " Restart production MD "
echo "========================================"
echo

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/02_RUN_GROMACS/04_MD"
[[ -s md.tpr && -s md.cpt ]] || { echo "Production TPR/checkpoint missing." >&2; exit 1; }

gmx mdrun -v -deffnm md -nb auto -nbfe auto -pme auto -pmefft auto -bonded auto -update auto -cpi md.cpt

cd ../..

echo
echo "========================================"
echo " Finished "
echo "========================================"
echo
