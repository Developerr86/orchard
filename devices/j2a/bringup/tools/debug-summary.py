#!/usr/bin/env python3
"""Summarise a J2A debug bundle (kit/omarchy-build/j2a-debug/debug-bundle): where the CPU went, which processes and
spawns cost the most, how late touches arrived, what simpledrm's copy and the NAND reads cost, and the boot.

    python3 tools/debug-summary.py debug/<stamp>/j2a-debug-<time>
"""
import collections
import json
import re
import sys
from pathlib import Path

HZ_TICKS = 100          # USER_HZ, ticks in /proc/<pid>/stat


def load(b):
    rows, marks, head = [], [], None
    for line in (b / "j2a-debug/samples.jsonl").read_text().splitlines():
        try:
            d = json.loads(line)
        except ValueError:
            continue
        if "start" in d:
            head = d
        elif "mark" in d:
            marks.append(d)
        elif "cpu" in d:
            rows.append(d)
    return head, rows, marks


def pct(a, b):
    return 100.0 * a / b if b else 0.0


def section(title):
    print(f"\n== {title}")


def main():
    b = Path(sys.argv[1])
    head, rows, marks = load(b)
    print(f"bundle {b.name}; {len(rows)} samples, {len(marks)} markers")
    if head:
        print("kernel:", " ".join(head["uname"][2:4]) if isinstance(head["uname"], list) else head["uname"])
        bogo = re.findall(r"BogoMIPS\s*:\s*([\d.]+)", head.get("cpuinfo", ""))
        print("BogoMIPS per core:", ", ".join(bogo) or "?")

    if rows:
        section("CPU split over the session (both cores)")
        tot = [sum(r["cpu"][i] for r in rows if len(r["cpu"]) == 7) for i in range(7)]
        names = ["user", "nice", "system", "idle", "iowait", "irq", "softirq"]
        all_ = sum(tot)
        print("  " + "  ".join(f"{n} {pct(t, all_):.1f}%" for n, t in zip(names, tot)))
        span = sum(r["dt"] for r in rows)
        print(f"  {span / 60:.1f} min sampled; context switches {sum(r['ctxt'] for r in rows) / span:.0f}/s; "
              f"forks {sum(r['forks'] for r in rows) / span:.2f}/s")
        busy = [r for r in rows if len(r["cpu"]) == 7 and pct(sum(r["cpu"]) - r["cpu"][3], sum(r["cpu"])) > 80]
        print(f"  samples with both cores over 80 % busy: {len(busy)} of {len(rows)}")

        section("Processes by CPU over the session (seconds of one core)")
        by = collections.Counter()
        cmd = {}
        for r in rows:
            for t in r["top"]:
                key = t["comm"]
                by[key] += t["ticks"] / HZ_TICKS
                cmd.setdefault(key, t["cmd"])
        for k, s in by.most_common(20):
            print(f"  {s:8.1f} s  {k:18s} {cmd[k][:90]}")

        section("Pressure (share of time some task waited), mean of avg10")
        for key in ("cpu_some", "memory_some", "io_some", "memory_full", "io_full"):
            v = [r["psi"][key]["avg10"] for r in rows if key in r.get("psi", {})]
            if v:
                print(f"  {key:12s} mean {sum(v) / len(v):5.1f} %, max {max(v):5.1f} %")
        vm = collections.Counter()
        for r in rows:
            vm.update(r.get("vm", {}))
        print("  paging:", dict(vm))
        last = rows[-1].get("mem", {})
        print("  memory at the end (KiB):", last)

        section("Interrupts per second (busiest)")
        irq = collections.Counter()
        for r in rows:
            irq.update(r.get("irq", {}))
        for k, n in irq.most_common(10):
            print(f"  {n / span:8.1f}/s  {k}")

        section("Kernel counters (first -> last sample)")
        k0, k1 = rows[0].get("k", {}), rows[-1].get("k", {})
        for k in sorted(k1):
            print(f"  {k:32s} {k0.get(k, 0):>14} -> {k1[k]:>14}  (+{k1[k] - k0.get(k, 0)})")
        c = {k: k1.get(k, 0) - k0.get(k, 0) for k in k1}
        if c.get("simpledrm.commits"):
            n = c["simpledrm.commits"]
            print(f"  simpledrm: {n / span:.1f} updates/s, {c['simpledrm.ns'] / n / 1e6:.2f} ms each, "
                  f"{c['simpledrm.pixels'] / n:.0f} px each, worst {k1['simpledrm.max_ns'] / 1e6:.1f} ms; "
                  f"{pct(c['simpledrm.ns'] / 1e9, span):.1f} % of one core")
        if c.get("apple-h2fmi-ro.reads"):
            n = c["apple-h2fmi-ro.reads"]
            print(f"  NAND: {n / span:.1f} page reads/s, {c['apple-h2fmi-ro.read_ns'] / n / 1e3:.0f} us each, "
                  f"worst {k1['apple-h2fmi-ro.read_max_ns'] / 1e3:.0f} us, "
                  f"lock wait {c['apple-h2fmi-ro.lock_wait_ns'] / 1e9:.2f} s")

    tl = b / "j2a-debug/touch.log"
    if tl.exists():
        section("Touches (evdev delivery to a reader)")
        lags = [int(m) for m in re.findall(r"^\S+ down .* lag (\d+) ms", tl.read_text(), re.M)]
        ups = len(re.findall(r"^\S+ up ", tl.read_text(), re.M))
        if lags:
            lags.sort()
            print(f"  {len(lags)} touches, {ups} lifts; lag median {lags[len(lags) // 2]} ms, "
                  f"90th {lags[int(len(lags) * .9)]} ms, max {lags[-1]} ms")
        else:
            print("  no touches recorded")

    tr = b / "kernel/trace.txt"
    if tr.exists():
        section("Process spawns (trace: sched_process_exec), most frequent")
        execs = collections.Counter(re.findall(r"sched_process_exec: filename=(\S+)", tr.read_text()))
        for f, n in execs.most_common(15):
            print(f"  {n:6d}  {f}")

    for name, title in (("system/analyze-time.txt", "Boot"), ("system/analyze-blame.txt", "Slowest units")):
        f = b / name
        if f.exists():
            section(title)
            print("\n".join("  " + x for x in f.read_text().splitlines()[:15]))
    f = b / "kernel/initcalls.txt"
    if f.exists():
        section("Slowest kernel initcalls (usecs)")
        print("\n".join("  " + x[:140] for x in f.read_text().splitlines()[:12]))

    for name in ("user/runtime/omarchy-shell.log",):
        f = b / name
        if f.exists():
            section("Qt render timings in the shell log")
            t = f.read_text(errors="replace")
            frames = [float(x) for x in re.findall(r"[Ff]rame rendered .*? in (\d+(?:\.\d+)?)\s*ms", t)]
            if frames:
                frames.sort()
                print(f"  {len(frames)} frames; median {frames[len(frames) // 2]:.0f} ms, "
                      f"90th {frames[int(len(frames) * .9)]:.0f} ms, max {frames[-1]:.0f} ms")
            else:
                print("  no frame timing lines found (look for qt.scenegraph.time lines by hand)")
            print(f"  {len(re.findall('diskcache', t, re.I))} QML disk-cache lines")


if __name__ == "__main__":
    main()
