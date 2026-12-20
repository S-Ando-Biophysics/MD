#!/usr/bin/env bash
# GROMACS 2026.2: temperature replica exchange (explicit solvent, NVT).
# Usage: bash T-REMD_03_GMX-MPI.sh [all|prepare|run|resume]
# Run after T-REMD_01_LEAP.sh and T-REMD_02_ACPYPE.sh.

set -euo pipefail
export LC_ALL=C

# ---------- Input / output ----------
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
TOP_INPUT="$SCRIPT_DIR/01_SETUP/leap.amb2gmx/leap_GMX.top"
START="$SCRIPT_DIR/02_RUN_T-REMD/03_NPT/05_FREE/npt_free.gro"
BASE_MDP="$SCRIPT_DIR/SETTINGS/GROMACS/md.mdp"
WORK="$SCRIPT_DIR/02_RUN_T-REMD/04_T-REMD"
TOP="$WORK/leap_GMX.top"

# ---------- Test settings (change for production) ----------
NREP=${NREP:-4}
TMIN=${TMIN:-300}
TMAX=${TMAX:-309}
DT=${DT:-0.002}              # ps
EQUIL_NS=${EQUIL_NS:-0.2}    # ns per replica
REMD_NS=${REMD_NS:-1}        # ns per replica
REPLEX=${REPLEX:-1000}       # steps between exchange attempts
ENERGY_STEPS=100
GPU_ID=${GPU_ID:-0}
OMP_THREADS=${OMP_THREADS:-2}
CHECKPOINT_MIN=${CHECKPOINT_MIN:-5}
GMX=${GMX:-gmx_mpi}

MODE=${1:-all}
if [[ "$MODE" == --prepare-only ]]; then MODE=prepare; fi

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# Convert ns to steps and reject a non-integral result.
steps() {
    awk -v ns="$1" -v dt="$DT" 'BEGIN {
        if (ns <= 0 || dt <= 0) exit 1
        n = ns*1000/dt
        if (n < 1 || n-int(n+0.5) > 0.0001 || int(n+0.5)-n > 0.0001) exit 1
        printf "%.0f\n", n
    }'
}

# Preserve the original MD settings except the explicit REMD overrides.
# Drop conventional -DPOSRES* macros; preserve other define tokens.
make_mdp() {
    local temp=$1 phase=$2 nsteps=$3 target=$4
    awk -v t="$temp" -v phase="$phase" -v dt="$DT" -v n="$nsteps" \
        -v calc="$ENERGY_STEPS" '
    BEGIN {
        keys="integrator dt nsteps tinit initstep simulationpart continuation genvel gentemp genseed ldseed tcoupl tcgrps taut reft pcoupl annealing annealingnpoints annealingtime annealingtemp nstcalcenergy nstenergy nstlog nstxoutcompressed compressedxgrps nstcheckpoint nstxout nstvout nstfout"
        split(keys,k," "); for(i in k) omit[k[i]]=1
    }
    {
        line=$0
        if (line ~ /^[[:space:]]*;/ || index(line,"=")==0) {print; next}
        split(line,a,"="); key=tolower(a[1]); gsub(/[[:space:]_-]/,"",key)
        if (key=="define") {
            value=substr(line,index(line,"=")+1); sub(/;.*/,"",value)
            count=split(value,tok,/[[:space:]]+/); out=""
            for(j=1;j<=count;j++) if(tok[j]!="" && tok[j]!~/^-DPOSRES/) out=out" "tok[j]
            print "define =" out
            next
        }
        if (!(key in omit)) print
    }
    END {
        print "\n; T-REMD overrides"
        print "integrator = md"
        print "dt = "dt
        print "nsteps = "n
        print "tinit = 0"
        print "init-step = 0"
        print "simulation-part = 1"
        print "continuation = "(phase=="equil"?"no":"yes")
        print "gen-vel = "(phase=="equil"?"yes":"no")
        print "gen-temp = "t
        print "gen-seed = -1"
        print "ld-seed = -1"
        print "tcoupl = V-rescale"
        print "tc-grps = System"
        print "tau-t = 1.0"
        print "ref-t = "t
        print "annealing = no"
        print "pcoupl = no"
        print "nstcalcenergy = "calc
        print "nstenergy = 1000"
        print "nstlog = 1000"
        print "nstxout-compressed = 1000"
        print "compressed-x-grps = System"
        print "nstxout = 0"
        print "nstvout = 0"
        print "nstfout = 0"
    }' "$BASE_MDP" > "$target"
}

prepare() {
    [[ ! -e "$WORK" ]] || die "$WORK already exists; preserve it before preparing again."
    [[ -f "$TOP_INPUT" ]] || die "Topology not found: $TOP_INPUT"
    [[ -f "$BASE_MDP" ]] || die "Original production MDP not found: $BASE_MDP"
    [[ "$NREP" =~ ^[0-9]+$ ]] && (( NREP >= 2 )) || die "NREP must be at least 2."
    [[ "$REPLEX" =~ ^[0-9]+$ ]] && (( REPLEX > 0 && REPLEX % ENERGY_STEPS == 0 )) \
        || die "REPLEX must be a positive multiple of $ENERGY_STEPS."
    awk -v lo="$TMIN" -v hi="$TMAX" 'BEGIN {exit !(lo>0 && hi>lo)}' \
        || die "Require TMAX > TMIN > 0."
    local eq_steps md_steps t d i=0 previous=0
    eq_steps=$(steps "$EQUIL_NS") || die "Invalid equilibration duration or dt."
    md_steps=$(steps "$REMD_NS") || die "Invalid production duration or dt."
    (( md_steps % REPLEX == 0 )) || die "REMD steps must be a multiple of REPLEX."

    MD_METHOD=T-REMD bash "$SCRIPT_DIR/GROMACS_03_GMX.sh" --prepare-only
    [[ -s "$START" ]] || die "NPT starting structure not found: $START"
    mkdir -p "$WORK"
    cp "$SCRIPT_DIR/02_RUN_T-REMD/00_TOPOLOGY/leap_GMX.top.original" "$TOP"
    cp "$BASE_MDP" "$WORK/original_md.mdp"
    cp "$START" "$WORK/start.gro"

    # Geometric temperature ladder, in increasing order.
    awk -v n="$NREP" -v lo="$TMIN" -v hi="$TMAX" 'BEGIN {
        for (i=0;i<n;i++) printf "%.3f\n",lo*exp(i*log(hi/lo)/(n-1))
    }' > "$WORK/temperatures.dat"

    while read -r t; do
        awk -v t="$t" -v prev="$previous" 'BEGIN{exit !(t>prev)}' \
            || die "Temperatures coincide after rounding."
        previous=$t
        ((i+=1))
        d=$(printf "rep%03d" "$i")
        printf '%s %s\n' "$d" "$t" >> "$WORK/replicas.dat"
        mkdir -p "$WORK/$d"
        make_mdp "$t" equil "$eq_steps" "$WORK/$d/nvt.mdp"
        make_mdp "$t" production "$md_steps" "$WORK/$d/remd.mdp"
    done < "$WORK/temperatures.dat"

    printf '%s\n' "$REPLEX" > "$WORK/replex.steps"
    printf 'Replica temperatures (K):\n'
    cat "$WORK/replicas.dat"

    while read -r d t; do
        echo "===== NVT equilibration: $d ($t K) ====="
        "$GMX" grompp -f "$WORK/$d/nvt.mdp" -c "$WORK/start.gro" \
            -p "$TOP" -o "$WORK/$d/nvt.tpr" -po "$WORK/$d/nvt_mdout.mdp" \
            2>&1 | tee "$WORK/$d/nvt_grompp.log"

        (
            cd "$WORK/$d"
            mpirun -np 1 --bind-to none "$GMX" mdrun -v -deffnm nvt \
                -ntomp "$OMP_THREADS" -nb gpu -gpu_id "$GPU_ID" \
                -cpt "$CHECKPOINT_MIN" 2>&1 | tee nvt_console.log
        )
        [[ -s "$WORK/$d/nvt.gro" && -s "$WORK/$d/nvt.cpt" ]] \
            || die "Missing equilibrated files for $d."

        "$GMX" grompp -f "$WORK/$d/remd.mdp" -c "$WORK/$d/nvt.gro" \
            -t "$WORK/$d/nvt.cpt" -p "$TOP" -o "$WORK/$d/remd.tpr" \
            -po "$WORK/$d/remd_mdout.mdp" 2>&1 | tee "$WORK/$d/remd_grompp.log"
    done < "$WORK/replicas.dat"

    touch "$WORK/.prepared"
    echo "All replicas prepared."
}

production() {
    local restart=$1 d t n c=0 interval
    local dirs=() args=()
    [[ -f "$WORK/.prepared" && -f "$WORK/replicas.dat" && -f "$WORK/replex.steps" ]] \
        || die "Preparation is incomplete. Run prepare first."
    read -r interval < "$WORK/replex.steps"

    while read -r d t; do
        [[ -s "$WORK/$d/remd.tpr" ]] || die "Missing TPR for $d."
        dirs+=("$WORK/$d")
        if [[ -s "$WORK/$d/remd.cpt" ]]; then ((c+=1)); fi
        if [[ "$restart" == no && ( -e "$WORK/$d/remd.log" || -e "$WORK/$d/remd.xtc" || -e "$WORK/$d/remd.edr" ) ]]; then
            die "Production outputs exist for $d. Use resume with all checkpoints, or start a fresh WORK directory."
        fi
    done < "$WORK/replicas.dat"
    n=${#dirs[@]}
    (( n >= 2 )) || die "Invalid replica list."
    if [[ "$restart" == yes ]]; then
        (( c == n )) || die "Resume requires a checkpoint for every replica ($c/$n found)."
        args=(-cpi remd.cpt -append)
    else
        (( c == 0 )) || die "Checkpoints already exist. Use resume."
    fi

    echo "===== T-REMD: $n replicas, exchange every $interval steps ====="
    mpirun -np "$n" --bind-to none "$GMX" mdrun \
        -multidir "${dirs[@]}" -deffnm remd -replex "$interval" \
        -ntomp "$OMP_THREADS" -nb gpu -gpu_id "$GPU_ID" \
        -cpt "$CHECKPOINT_MIN" -v "${args[@]}" \
        2>&1 | tee -a "$WORK/remd_console.log"

    echo "Reference-temperature outputs: $WORK/rep001/remd.xtc and remd.tpr"
}

case "$MODE" in
    all)     prepare; production no ;;
    prepare) prepare ;;
    run)     production no ;;
    resume)  production yes ;;
    *)       die "Usage: bash $0 [all|prepare|run|resume]" ;;
esac
