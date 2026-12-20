#!/usr/bin/env bash
# Select GROMACS or T-REMD trajectory; use GMX_METHOD when both exist.
gromacs_trajectory_paths() {
    local root="$1" method="${GMX_METHOD:-}"
    if [[ -z "$method" ]]; then
        if [[ -d "$root/02_RUN_GROMACS" && -d "$root/02_RUN_T-REMD" ]]; then
            echo 'Both GROMACS and T-REMD directories exist. Set GMX_METHOD=GROMACS or GMX_METHOD=T-REMD.' >&2
            return 1
        elif [[ -d "$root/02_RUN_GROMACS" ]]; then
            method=GROMACS
        elif [[ -d "$root/02_RUN_T-REMD" ]]; then
            method=T-REMD
        else
            echo 'No 02_RUN_GROMACS or 02_RUN_T-REMD directory found.' >&2
            return 1
        fi
    fi
    case "$method" in
        GROMACS)
            TPR="$root/02_RUN_GROMACS/04_MD/md.tpr"
            XTC="$root/02_RUN_GROMACS/04_MD/md.xtc"
            ;;
        T-REMD)
            TPR="$root/02_RUN_T-REMD/04_T-REMD/rep001/remd.tpr"
            XTC="$root/02_RUN_T-REMD/04_T-REMD/rep001/remd.xtc"
            ;;
        *) echo "Invalid GMX_METHOD: $method" >&2; return 1 ;;
    esac
}
