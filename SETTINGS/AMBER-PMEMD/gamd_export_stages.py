#!/usr/bin/env python3
"""Export the four internal GaMD preparation phases without restarting PMEMD."""
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import numpy as np
from pmemd_restart_plan import param, restart_time
from pmemd_trajin_plan import trajectory_times


def stage_plan(config):
    dt = param(config, "dt", float)
    ntwx = param(config, "ntwx", int)
    target = param(config, "nstlim", int)
    cprep = param(config, "ntcmdprep", int)
    cmd = param(config, "ntcmd", int)
    bprep = param(config, "ntebprep", int)
    eb = param(config, "nteb", int)
    if not math.isfinite(dt) or dt <= 0 or ntwx <= 0:
        raise ValueError("dt and ntwx must be positive.")
    if not (0 < cprep < cmd and 0 < bprep < eb and target == cmd + eb):
        raise ValueError("Expected four positive preparation phases and nstlim = ntcmd + nteb.")
    boundaries = (0, cprep, cmd, cmd + bprep, target)
    if any(step % ntwx for step in boundaries):
        raise ValueError("Each GaMD phase boundary must be an exact multiple of ntwx to export its final structure.")
    names = ("01_CMD_PREP", "02_CMD_STATISTICS", "03_BOOST_PREP", "04_ADAPTIVE_BOOST_EQUIL")
    return dt, ntwx, list(zip(names, boundaries[:-1], boundaries[1:]))


def atom_records(path):
    if not path.is_file():
        return False
    with path.open(errors="replace") as handle:
        return any(line.startswith(("ATOM  ", "HETATM")) for line in handle)


def run_cpptraj(directory, input_name, commands):
    (directory / input_name).write_text(commands)
    command = [os.environ.get("CPPTRAJ", "cpptraj"), "-i", input_name]
    with (directory / (Path(input_name).stem + ".out")).open("w") as log:
        process = subprocess.Popen(command, cwd=directory, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, text=True, errors="replace")
        assert process.stdout is not None
        for line in process.stdout:
            print(line, end="", flush=True)
            log.write(line)
        if process.wait():
            raise RuntimeError(f"CPPTRAJ failed: {directory / input_name}")


def export(root):
    equil = root / "04_GaMD_EQUIL"
    top = root / "00_TOPOLOGY/leap.prmtop"
    start = root / "03_NPT/06_FREE/md.ncrst"
    if not (equil / "COMPLETE").is_file():
        raise ValueError("GaMD preparation must finish before exporting phases.")
    dt, ntwx, stages = stage_plan((equil / "input.in").read_text())
    for path in (top, start, equil / "md.nc", equil / "md.ncrst"):
        if not path.is_file() or not path.stat().st_size:
            raise ValueError(f"Required file missing or empty: {path}")
    times = trajectory_times(equil / "md.nc")
    t0 = restart_time(start)
    t1 = restart_time(equil / "md.ncrst")
    interval = dt * ntwx
    target = stages[-1][2]
    tol = min(interval / 10, max(0.001, 4 * abs(np.spacing(np.float32(max(abs(t0), abs(t1)))))))
    expected = t0 + interval * np.arange(1, target // ntwx + 1)
    # AMBER may save the starting frame in some configurations. Exclude it if present.
    first = int(np.searchsorted(times, t0 + tol, side="right"))
    if abs(t1 - t0 - target * dt) > tol or len(times) - first != len(expected):
        raise ValueError("GaMD trajectory or restart does not cover all requested phases.")
    if not np.allclose(times[first:], expected, atol=tol, rtol=0):
        raise ValueError("Missing or inconsistent trajectory times; cannot locate exact phase boundaries.")

    for name, lo, hi in stages:
        path = equil / name
        frame_lo = first + lo // ntwx + 1
        frame_hi = first + hi // ntwx
        count = frame_hi - frame_lo + 1
        meta = (
            "phase\tstart_step\tend_step\tstart_ps_relative\tend_ps_relative\t"
            "source_first_frame\tsource_last_frame\tframe_count\n"
            f"{name}\t{lo}\t{hi}\t{lo*dt:.6f}\t{hi*dt:.6f}\t{frame_lo}\t{frame_hi}\t{count}\n"
        )
        if path.exists():
            if ((path / "EXPORT_COMPLETE").is_file()
                    and (path / "stage_info.tsv").is_file()
                    and (path / "stage_info.tsv").read_text() == meta
                    and atom_records(path / "md.pdb")
                    and (path / "md.nc").is_file()
                    and np.allclose(trajectory_times(path / "md.nc"),
                                    times[frame_lo-1:frame_hi], rtol=0, atol=tol)):
                print(f"Already exported: {name}", flush=True)
                continue
            raise ValueError(f"Existing phase folder is incomplete or inconsistent; preserve/rename it: {path}")
        print(f"Exporting {name}: {lo*dt/1000:g}–{hi*dt/1000:g} ns (frames {frame_lo}–{frame_hi})", flush=True)
        tmp = Path(tempfile.mkdtemp(prefix=f".{name}.", dir=equil))
        try:
            # Relative paths remain valid after renaming the temporary directory.
            common = "parm ../../00_TOPOLOGY/leap.prmtop\n"
            run_cpptraj(tmp, "trajectory.in", common +
                        f"trajin ../md.nc {frame_lo} {frame_hi}\n"
                        "trajout md.nc netcdf\nrun\nquit\n")
            run_cpptraj(tmp, "structure.in", common +
                        f"trajin ../md.nc {frame_hi} {frame_hi}\n"
                        "trajout md.pdb pdb\nrun\nquit\n")
            exported = trajectory_times(tmp / "md.nc")
            if len(exported) != count or not np.allclose(exported, times[frame_lo-1:frame_hi], atol=tol, rtol=0):
                raise ValueError(f"Exported trajectory does not match original times: {name}")
            if not atom_records(tmp / "md.pdb"):
                raise ValueError(f"No atom records in exported PDB: {name}")
            (tmp / "stage_info.tsv").write_text(meta)
            (tmp / "EXPORT_COMPLETE").touch()
            tmp.rename(path)
        except BaseException:
            shutil.rmtree(tmp, ignore_errors=True)
            raise
        print(f"PDB saved: {path / 'md.pdb'}", flush=True)


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--check-settings":
        stage_plan(Path(sys.argv[2]).read_text())
    elif len(sys.argv) == 2:
        export(Path(sys.argv[1]).resolve())
    else:
        raise ValueError("Usage: gamd_export_stages.py ROOT or --check-settings INPUT")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, KeyError, IndexError, TypeError) as exc:
        sys.exit(f"GaMD phase export failed: {exc}")
