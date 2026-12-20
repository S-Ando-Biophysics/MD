#!/usr/bin/env python3
"""Generate an unambiguous CPPTRAJ production input list from a PMEMD restart chain."""
import csv
import math
import re
import subprocess
import sys
from pathlib import Path

import numpy as np
from pmemd_restart_plan import param, restart_time


def trajectory_times(path):
    try:
        from netCDF4 import Dataset
    except ImportError:
        from scipy.io import netcdf_file
        dataset = netcdf_file(str(path), "r", mmap=False)
    else:
        dataset = Dataset(str(path), "r")
    try:
        time = np.asarray(dataset.variables["time"][:], dtype=float).reshape(-1)
        if not len(time) or not np.isfinite(time).all() or np.any(np.diff(time) <= 0):
            raise ValueError(f"Missing or non-monotonic frame time: {path}")
        if dataset.variables["coordinates"].shape[0] != len(time):
            raise ValueError(f"Coordinate/time count mismatch: {path}")
        return time
    finally:
        dataset.close()


def source_path(root, segment):
    # Resolve recorded paths by their final components to allow a moved project.
    text = (segment / "source_checkpoint.txt").read_text().strip()
    p = Path(text)
    if p.name == "start.ncrst":
        return root / p.name
    if p.name == "md.ncrst" and re.fullmatch(r"segment_\d+", p.parent.name):
        parent = root / p.parent.name
        if int(parent.name.split("_")[-1]) >= int(segment.name.split("_")[-1]):
            raise ValueError(f"Non-earlier source checkpoint: {segment}")
        return parent / p.name
    raise ValueError(f"Unrecognized checkpoint source: {text}")


def main():
    root = Path(sys.argv[1]).resolve()
    out = Path(sys.argv[2]).resolve()
    planner = Path(__file__).with_name("pmemd_restart_plan.py")
    plan = subprocess.check_output([sys.executable, str(planner), str(root)], text=True)
    _, remaining, selected = plan.strip().split("\t")
    checkpoint = Path(selected)
    start = root / "start.ncrst"
    if checkpoint == start:
        raise ValueError("No checkpointed production frames")
    if int(remaining):
        print("Processing completed checkpointed portion only.", file=sys.stderr)
    chain = []
    while checkpoint != start:
        segment = checkpoint.parent
        previous = source_path(root, segment)
        chain.append((segment, previous, checkpoint))
        checkpoint = previous
    chain.reverse()
    counter = 0
    origin = restart_time(start)
    with (out / "trajin.in").open("w") as inp, (out / "frame_map.tsv").open("w", newline="") as mapping:
        writer = csv.writer(mapping, delimiter="\t", lineterminator="\n")
        writer.writerow(["output_frame", "segment", "segment_frame", "source_time_ps", "production_time_ps"])
        for segment, previous, ending in chain:
            conf = (segment / "input.in").read_text()
            interval = param(conf, "dt", float) * param(conf, "ntwx", int)
            if interval <= 0:
                raise ValueError("Invalid trajectory interval")
            t0, t1 = restart_time(previous), restart_time(ending)
            count = round((t1 - t0) / interval)
            # NetCDF time can be single precision. Never accept half a frame as rounding.
            tol = min(interval / 10, max(0.001, 4 * abs(np.spacing(np.float32(max(abs(t0), abs(t1)))))))
            if count <= 0 or abs(t1 - t0 - count * interval) > tol:
                raise ValueError(f"Checkpoint does not align to trajectory interval: {segment}")
            trajectory = segment / "md.nc"
            times = trajectory_times(trajectory)
            first = int(np.searchsorted(times, t0 + tol, side="right"))
            last = first + count
            expected = t0 + interval * np.arange(1, count + 1)
            if last > len(times) or not np.allclose(times[first:last], expected, rtol=0, atol=tol):
                raise ValueError(f"Missing or inconsistent checkpointed frames: {trajectory}")
            link = out / f"{segment.name}.nc"
            link.symlink_to(trajectory)
            inp.write(f"trajin {link.name} {first+1} {last}\n")
            for i in range(first, last):
                counter += 1
                writer.writerow([counter, segment.name, i + 1, f"{times[i]:.6f}", f"{times[i]-origin:.6f}"])
    print(f"Selected {counter} checkpointed production frames from {len(chain)} segments.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, KeyError, IndexError, subprocess.CalledProcessError) as exc:
        sys.exit(f"Trajectory planning failed: {exc}")
