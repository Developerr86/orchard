#!/usr/bin/python3
"""Restart the Omarchy shell (qs) as tablet with its own environment, plus KEY=VALUE pairs given as arguments.
stderr/stdout go to /run/user/1000/qs-restart.log. Run as root."""
import os, subprocess, sys, time
pid = int(subprocess.check_output(["pgrep", "-f", "^qs -p /usr/share/omarchy/shell/shell.qml"]).split()[0])
env = dict(kv.split("=", 1) for kv in open(f"/proc/{pid}/environ").read().split("\0") if "=" in kv)
argv = open(f"/proc/{pid}/cmdline").read().split("\0")[:-1]
env.pop("OMARCHY_START_LOCKED", None)
for a in sys.argv[1:]:
    k, _, v = a.partition("=")
    if v == "": env.pop(k, None)
    else: env[k] = v
os.kill(pid, 15)
for _ in range(50):
    if not os.path.exists(f"/proc/{pid}"): break
    time.sleep(0.1)
log = open("/run/user/1000/qs-restart.log", "wb")
os.chown("/run/user/1000/qs-restart.log", 1000, 1000)
# Into labwc's login-session cgroup first: polkit (Wi-Fi, power) only trusts processes in the active session.
labwc = subprocess.check_output(["pgrep", "-ox", "labwc"]).split()[0].decode()
session_cg = "/sys/fs/cgroup" + open(f"/proc/{labwc}/cgroup").read().strip().split(":", 2)[2]
def child():
    open(session_cg + "/cgroup.procs", "w").write(str(os.getpid()))
    os.setsid(); os.setgid(1000); os.initgroups("tablet", 1000); os.setuid(1000); os.chdir(env.get("HOME", "/"))
p = subprocess.Popen(argv, env=env, stdout=log, stderr=log, stdin=subprocess.DEVNULL, preexec_fn=child)
print("restarted qs", p.pid, argv)
