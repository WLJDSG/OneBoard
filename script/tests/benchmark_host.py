"""只读采样当前安装版 OneBoard 主进程，按单核 CPU 与物理内存口径比较相同时间窗口。"""
import argparse
import re
import statistics
import subprocess
import time


def host_pid():
    binary = "/Applications/OneBoard.app/Contents/MacOS/OneBoard"
    rows = subprocess.check_output(["ps", "-axo", "pid=,ppid=,comm="], text=True)
    candidates = [row.split()[0] for row in rows.splitlines() if row.split(maxsplit=2)[1:] == ["1", binary]]
    if len(candidates) != 1:
        raise SystemExit("需要唯一的已安装 OneBoard 主进程")
    return candidates[0]


def sample(pid):
    cpu, rss = subprocess.check_output(["ps", "-p", pid, "-o", "time=,rss="], text=True).split()
    seconds = sum(float(part) * 60**i for i, part in enumerate(reversed(cpu.split(":"))))
    return time.monotonic(), seconds, int(rss) / 1024


def footprint(pid):
    summary = subprocess.run(["vmmap", "-summary", pid], text=True, capture_output=True, timeout=10)
    match = re.search(r"Physical footprint:\s+([\d.]+)([KMG])", summary.stdout)
    if not match:
        raise SystemExit("无法读取物理内存占用，未使用 RSS 替代")
    return float(match[1]) * {"K": 1 / 1024, "M": 1, "G": 1024}[match[2]]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=int, default=150)
    args = parser.parse_args()
    if not 1 <= args.seconds <= 3600:
        parser.error("采样时长应在 1 到 3600 秒之间")
    pid = host_pid()
    start, base, _ = sample(pid)
    resident, physical = [], []
    for i in range(args.seconds + 1):
        time.sleep(max(0, start + i - time.monotonic()))
        now, cpu, rss = sample(pid)
        resident.append(rss)
        if i % 15 == 0:
            physical.append(footprint(pid))
            print(f"{now - start:.1f}s CPU {cpu - base:.2f}s RSS {rss:.2f} MiB "
                  f"physical {physical[-1]:.2f} MiB", flush=True)
    if host_pid() != pid:
        raise SystemExit("采样期间主进程已变化")
    print(f"avgCPU={100 * (cpu - base) / (now - start):.2f}%, "
          f"rssMedian={statistics.median(resident):.2f}, "
          f"footprintMedian={statistics.median(physical):.2f}, footprintMax={max(physical):.2f}")


if __name__ == "__main__":
    main()
