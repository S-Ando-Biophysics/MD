#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source ~/miniconda3/etc/profile.d/conda.sh

cd "$SCRIPT_DIR/01_SETUP"

conda activate acpype
acpype -p leap.prmtop -x leap.inpcrd
conda deactivate
