#!/usr/bin/env python3
"""Run PMEMD and show live progress from its own energy-information files."""
import argparse
import math
import re
import signal
import subprocess
import sys
import time
from pathlib import Path


def read_param(text, key, cast, default=None):
    # Remove Fortran namelist comments before reading active assignments.
    clean = re.sub(r"(?m)!.*$", "", text)
    match = re.search(r"(?im)\b" + re.escape(key) + r"\s*=\s*([^,\s/]+)", clean)
    return cast(match.group(1)) if match else default


def duration(seconds):
    if not math.isfinite(seconds) or seconds < 0:
        return "--"
    seconds = int(seconds)
    days, seconds = divmod(seconds, 86400)
    hours, seconds = divmod(seconds, 3600)
    minutes, seconds = divmod(seconds, 60)
    return (f"{days}d " if days else "") + f"{hours:02d}:{minutes:02d}:{seconds:02d}"


def sim_time(ps):
    return f"{ps/1000:.3f} ns" if ps >= 1000 else f"{ps:.2f} ps"


FLOAT = r"[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[EeDd][-+]?\d+)?"


def number(pattern, text):
    match = re.search(pattern, text, re.IGNORECASE)
    if not match:
        return None
    val = float(match.group(1).replace("D", "E").replace("d", "e"))
    return val if math.isfinite(val) else None


def tail_text(path, size=65536):
    try:
        with path.open("rb") as stream:
            stream.seek(0, 2)
            stream.seek(max(0, stream.tell() - size))
            return stream.read().decode("utf-8", "replace")
    except OSError:
        return ""


def read_progress(path, minimize):
    text = tail_text(path)
    if minimize:
        # AMBER minimization prints a table rather than the MD NSTEP = line.
        records = list(re.finditer(r"(?im)^\s*NSTEP\s+ENERGY\s+RMS\s+GMAX[^\n]*\n\s*(\d+)\s+(" + FLOAT + r")", text))
        if not records:
            return None
        match = records[-1]
        return (int(match.group(1)), None, None,
                float(match.group(2).replace("D", "E").replace("d", "e")))
    records = list(re.finditer(r"(?im)^\s*NSTEP\s*=\s*(\d+)\b", text))
    if not records:
        return None
    match = records[-1]
    block = text[match.start():]
    return (int(match.group(1)),
            number(r"TIME\s*\(PS\)\s*=\s*(" + FLOAT + ")", block),
            number(r"TEMP\s*\(K\)\s*=\s*(" + FLOAT + ")", block),
            None)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--label", required=True)
    parser.add_argument("--target", type=int, default=None, help="Total production steps across segments")
    parser.add_argument("--offset", type=int, default=0, help="Previously completed production steps")
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command
    if command and command[0] == "--":
        command = command[1:]
    if not command:
        parser.error("Missing PMEMD command")
    def option(name):
        return Path(command[command.index(name) + 1])
    input_path = option("-i")
    info_path = option("-inf")
    output_path = option("-o")
    settings = input_path.read_text()
    minimize = read_param(settings, "imin", int, 0) == 1
    target_segment = read_param(settings, "maxcyc" if minimize else "nstlim", int)
    dt = read_param(settings, "dt", float, 0.002)
    target = args.target if args.target is not None else target_segment
    if not target_segment or target_segment <= 0 or not target or args.offset < 0 or args.offset + target_segment != target:
        raise ValueError("Invalid progress step limits")
    if dt <= 0:
        raise ValueError("Invalid time step")
    cMD = read_param(settings, "ntcmd", int, 0)
    nteb = read_param(settings, "nteb", int, 0)
    # Only the per-run input copy is changed. User settings files and MD conditions remain intact.
    if read_param(settings, "mdinfo_flush_interval", int) is None:
        settings, count = re.subn(r"(?im)^([ \t]*&cntrl\b[^\n]*\n)", r"\1  mdinfo_flush_interval = 5,\n", settings, count=1)
        if count != 1:
            raise ValueError("Could not locate &cntrl namelist")
        input_path.write_text(settings)
    # Prefer time relative to the actual restart; NSTEP is normally segment-local.
    t0 = read_param(settings, "t", float, 0.0)
    if not minimize and read_param(settings, "irest", int, 0) == 1:
        try:
            from pmemd_restart_plan import restart_time
            t0 = restart_time(option("-c"))
        except (OSError, ValueError, RuntimeError, KeyError, IndexError, ImportError):
            t0 = None

    print(f"\n--- {args.label} ---", flush=True)
    if not minimize:
        print(f"Target: {sim_time(target * dt)} | already checkpointed: {sim_time(args.offset * dt)}", flush=True)
    started = time.monotonic()
    proc = subprocess.Popen(command)
    received = []
    def on_signal(signum, _frame):
        if not received:
            received.append(signum)
            if proc.poll() is None:
                try:
                    proc.send_signal(signum)
                except ProcessLookupError:
                    pass
    old_handlers = {sig: signal.signal(sig, on_signal) for sig in (signal.SIGINT, signal.SIGTERM)}
    last_step = -1
    last_print = -30.0
    last_record = None
    try:
        while True:
            code = proc.poll()
            elapsed = max(time.monotonic() - started, 1e-6)
            # md.info is a small heartbeat; md.out may hold a newer final record.
            records = []
            for path in (info_path, output_path):
                record = read_progress(path, minimize)
                if record is None:
                    continue
                step, md_time, temp, energy = record
                if not minimize and md_time is not None and t0 is not None:
                    relative = round((md_time - t0) / dt)
                    if 0 <= relative <= target_segment:
                        step = relative
                if 0 <= step <= target_segment:
                    records.append((step, temp, energy))
            if records:
                best = max(records, key=lambda r: r[0])
                if best[0] >= last_step:
                    last_record = best
            if last_record is not None:
                step, temp, energy = last_record
                if step > last_step or code is not None:
                    if minimize:
                        line = f"Cycle {step:,}/{target_segment:,} (maximum) | elapsed {duration(elapsed)}"
                        if energy is not None and math.isfinite(energy):
                            line += f" | Energy {energy:.3f} kcal/mol"
                    else:
                        total_step = args.offset + step
                        speed = step * dt / 1000 * 86400 / elapsed
                        eta = (target_segment - step) * elapsed / step if step > 0 else math.inf
                        line = (f"{100 * total_step / target:6.2f}% | "
                                f"Step {total_step:,}/{target:,} | "
                                f"{sim_time(total_step * dt)} / {sim_time(target * dt)}")
                        if cMD or nteb:
                            phase = "cMD statistics" if step <= cMD else "GaMD boost equilibration" if step <= cMD + nteb else "GaMD"
                            line += f" | {phase}"
                        if temp is not None:
                            line += f" | T {temp:.1f} K"
                        if step > 0:
                            line += f" | {speed:.2f} ns/day | ETA ~{duration(eta)}"
                        line += f" | elapsed {duration(elapsed)}"
                    print(line, flush=True)
                    last_step = step
                    last_print = elapsed
                elif elapsed - last_print >= 30:
                    print(f"Running | last reported step {last_step:,} | elapsed {duration(elapsed)}", flush=True)
                    last_print = elapsed
            elif elapsed - last_print >= 30 and code is None:
                print(f"Running | waiting for energy output | elapsed {duration(elapsed)}", flush=True)
                last_print = elapsed
            if code is not None:
                break
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                pass
        if received:
            print(f"Interrupted | elapsed {duration(elapsed)}", flush=True)
            return 128 + received[0]
        if code:
            print(f"PMEMD exited with status {code}; see {output_path}.", file=sys.stderr, flush=True)
            return code if code > 0 else 128 - code
        print(f"Finished | elapsed {duration(elapsed)}", flush=True)
        return 0
    finally:
        for sig, handler in old_handlers.items():
            signal.signal(sig, handler)
        if proc.poll() is None:
            proc.terminate()
            proc.wait()


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, IndexError) as exc:
        sys.exit(f"PMEMD progress: {exc}")
