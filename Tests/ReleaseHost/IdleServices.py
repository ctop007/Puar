"""Inspect only the specified running, signed app's internet sockets and children."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import time


def verify_pid(pid, program):
    status = subprocess.run(["/bin/ps", "-p", str(pid), "-o", "comm="], capture_output=True, text=True)
    if status.returncode != 0 or Path(status.stdout.strip()).resolve() != program:
        raise SystemExit("指定的 Puar PID 已退出或对应其他程序。")


bundle = Path(sys.argv[1]).resolve(strict=True)
report = Path(sys.argv[2])
subprocess.run(["/usr/bin/codesign", "--verify", "--strict", bundle], check=True)
program = (bundle / "Contents/MacOS/Puar").resolve(strict=True)
pid = str(int(sys.argv[3]))
verify_pid(pid, program)
samples = []
started = time.monotonic()
for index in range(12):
    verify_pid(pid, program)
    children = subprocess.run(["/usr/bin/pgrep", "-P", pid], capture_output=True, text=True)
    sockets = subprocess.run(["/usr/sbin/lsof", "-nP", "-a", "-p", pid, "-i", "-F", "f"],
                             capture_output=True, text=True)
    if children.returncode not in (0, 1) or sockets.returncode not in (0, 1) or sockets.stderr.strip():
        raise SystemExit("系统未能提供进程或套接字清单。")
    samples.append({"atSeconds": round(time.monotonic() - started, 2),
                    "children": len(children.stdout.split()),
                    "openInternetFDs": sum(line.startswith("f") for line in sockets.stdout.splitlines())})
    if index + 1 < 12:
        time.sleep(5)
evidence = {
    "scope": "签名应用在仅菜单栏常驻时的 12 次快照。统计其子进程和互联网套接字数量。",
    "pid": int(pid), "sampleIntervalSeconds": 5,
    "executableSHA256": hashlib.sha256(program.read_bytes()).hexdigest(), "samples": samples,
}
report.write_text(json.dumps(evidence, ensure_ascii=False, indent=2) + "\n")
print("已记录 12 次子进程及互联网套接字快照。")
