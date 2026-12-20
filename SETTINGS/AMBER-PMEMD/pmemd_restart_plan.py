#!/usr/bin/env python3
"""Plan remaining production steps from AMBER NetCDF coordinate/velocity restarts."""
import math
import re
import sys
from pathlib import Path

def restart_time(path):
    try:
        from netCDF4 import Dataset
    except ImportError:
        try:
            from scipy.io import netcdf_file
        except ImportError:
            raise RuntimeError("Install netCDF4 (e.g. conda install -c conda-forge netcdf4).")
        dataset = netcdf_file(str(path), "r", mmap=False)
    else:
        dataset = Dataset(str(path), "r")
    try:
        variables = dataset.variables
        for name in ("coordinates", "velocities", "cell_lengths", "cell_angles", "time"):
            if name not in variables:
                raise ValueError(f"Missing {name}")
        value = float(variables["time"][...].reshape(-1)[0])
        if not math.isfinite(value):
            raise ValueError("Invalid restart time")
        # Force a read of all arrays; a truncated checkpoint must not be selected.
        import numpy as np
        for name in ("coordinates", "velocities", "cell_lengths", "cell_angles"):
            if not np.isfinite(variables[name][...]).all():
                raise ValueError(f"Non-finite {name}")
        return value
    finally:
        dataset.close()

def param(text, key, cast):
    matches = re.findall(r"(?im)^\s*" + key + r"\s*=\s*([^,\s]+)", text)
    if len(matches) != 1:
        raise ValueError(f"Expected exactly one {key} entry in production.in")
    return cast(matches[0])

def main():
    directory = Path(sys.argv[1]).resolve()
    conf = (directory / "production.in").read_text()
    dt = param(conf, "dt", float)
    target = param(conf, "nstlim", int)
    ntwr = param(conf, "ntwr", int)
    ntwx = param(conf, "ntwx", int)
    if dt <= 0 or target <= 0 or ntwr <= 0 or ntwx <= 0 or ntwr % ntwx or target % ntwr:
        raise ValueError("Require positive dt/nstlim/ntwr/ntwx, ntwr divisible by ntwx, and nstlim divisible by ntwr.")
    initial = directory / "start.ncrst"
    t0 = restart_time(initial)
    segments = sorted((p for p in directory.glob("segment_*") if re.fullmatch(r"segment_\d+", p.name)), key=lambda p: int(p.name.split("_")[-1]))
    candidate, completed = initial, 0
    for segment in segments:
        path = segment / "md.ncrst"
        if not path.exists():
            print(f"Warning: no restart in {segment.name}; skip.", file=sys.stderr)
            continue
        try:
            elapsed = restart_time(path) - t0
            # Output checkpoints align to ntwr; allow tiny restart-time roundoff.
            steps = round(elapsed / (dt * ntwr)) * ntwr
            if abs(elapsed - steps * dt) > min(0.1, dt * ntwr / 10):
                raise ValueError("restart time not aligned to checkpoint interval")
            if steps < completed or steps > target:
                raise ValueError("restart time outside current production range")
            if steps > completed:
                candidate, completed = path, steps
        except (OSError, ValueError, IndexError, KeyError, TypeError, OverflowError) as error:
            print(f"Warning: ignoring {path}: {error}", file=sys.stderr)
    next_number = int(segments[-1].name.split("_")[-1]) + 1 if segments else 1
    print(f"{next_number}\t{target-completed}\t{candidate}")

if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, ValueError, IndexError) as error:
        sys.exit(f"Restart planning failed: {error}")
