#!/usr/bin/python3
"""Run Firefox as tablet on the session's display (the environment of the running shell) for argv[1] seconds,
then ask it to quit (SIGTERM) and wait. Used inside fx-seed.sh's mount namespace."""
import os, signal, subprocess, sys, time
Q = int(subprocess.check_output(["pgrep", "-f", "^qs -p /usr/share/omarchy/shell/shell.qml"]).split()[0])
env = dict(kv.split("=", 1) for kv in open(f"/proc/{Q}/environ").read().split("\0") if "=" in kv)
for k in ("LD_PRELOAD", "QS_UNITCACHE_SRC", "QS_UNITCACHE_DIR", "QS_UNITCACHE_VERBOSE", "QT_LOGGING_RULES"):
    env.pop(k, None)
def child():
    os.setsid(); os.setgid(1000); os.initgroups("tablet", 1000); os.setuid(1000); os.chdir("/home/tablet")
p = subprocess.Popen(["/usr/lib/firefox/firefox"], env=env, preexec_fn=child,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(float(sys.argv[1]))
p.send_signal(signal.SIGTERM)
for _ in range(150):
    if p.poll() is not None:
        break
    time.sleep(0.2)
print("firefox exited" if p.poll() is not None else "firefox still running: killed")
os.killpg(p.pid, signal.SIGKILL) if p.poll() is None else None
time.sleep(2)
