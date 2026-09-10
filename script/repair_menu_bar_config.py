#!/usr/bin/env python3
"""检查用户提供的 ControlCenter 配置副本；仅输出定向修复副本，不修改系统原件。

默认只检查。--output 指定不存在的文件时，保留输入作为原始备份并输出修复副本。
不需要第三方依赖；供开发诊断使用，不能作为用户 Mac 上的 Python 可用性假设。
"""
import argparse
import copy
import os
import plistlib
from pathlib import Path

TARGET = "com.oneboard.mac"


def bundle(location):
    if not isinstance(location, dict) or set(location) != {"bundle"}:
        return None
    value = location["bundle"]
    if not isinstance(value, dict) or set(value) != {"_0"}:
        return None
    return value["_0"] if isinstance(value["_0"], str) else None


def plan(raw):
    outer = plistlib.loads(raw)
    if not isinstance(outer, dict) or not isinstance(outer.get("trackedApplications"), bytes):
        raise ValueError("不认识该系统配置结构；未修改")
    entries = plistlib.loads(outer["trackedApplications"])
    # 已确认的 macOS 26 格式是位置键、记录值交替排列的数组。
    if not isinstance(entries, list) or len(entries) % 2:
        raise ValueError("不认识 trackedApplications 结构；未修改")
    pairs = list(zip(entries[::2], entries[1::2]))
    own = [(key, value) for key, value in pairs if bundle(key) == TARGET]
    if len(own) != 1:
        raise ValueError("正式版自身记录缺失或重复；未修改")
    key, value = own[0]
    if not isinstance(value, dict) or value.get("location") != key or value.get("isAllowed") is not True:
        raise ValueError("正式版未明确允许显示；保留用户选择，未修改")
    repaired = copy.deepcopy(entries)
    removed = 0
    for index, (key, value) in enumerate(pairs):
        host = bundle(key)
        if host is None or host == TARGET or not isinstance(value, dict):
            continue
        if value.get("location") != key or value.get("isAllowed") is not False:
            continue
        locations = value.get("menuItemLocations")
        if not isinstance(locations, list):
            continue
        kept = [location for location in locations if bundle(location) != TARGET]
        removed += len(locations) - len(kept)
        repaired[index * 2 + 1]["menuItemLocations"] = kept
    if not removed:
        return None, 0
    patched = copy.deepcopy(outer)
    patched["trackedApplications"] = plistlib.dumps(repaired, fmt=plistlib.FMT_BINARY, sort_keys=False)
    output = plistlib.dumps(patched, fmt=plistlib.FMT_BINARY if raw.startswith(b"bplist") else plistlib.FMT_XML, sort_keys=False)
    # 独立解码核对：仅这些禁用宿主中的精确目标关联允许变化。
    checked = plistlib.loads(output)
    if {k: v for k, v in checked.items() if k != "trackedApplications"} != {k: v for k, v in outer.items() if k != "trackedApplications"}:
        raise ValueError("输出校验失败；未修改")
    if plistlib.loads(checked["trackedApplications"]) != repaired:
        raise ValueError("关联输出校验失败；未修改")
    return output, removed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path, help="通过 Finder 取得的配置副本")
    parser.add_argument("--output", type=Path, help="新的修复副本路径；不指定则只检查")
    args = parser.parse_args()
    # 只接受副本，禁止以此工具直接改写用户系统目录或覆盖原备份。
    source = args.input.resolve(strict=True)
    system = Path.home() / "Library"
    if system == source or system in source.parents:
        parser.error("请使用用户通过 Finder 提供的配置副本，不直接处理系统原件")
    raw = source.read_bytes()
    try:
        output, count = plan(raw)
    except (ValueError, plistlib.InvalidFileException) as error:
        parser.exit(2, str(error) + "\n")
    print("已知错误关联数量:", count)
    if output is None or args.output is None:
        print("只检查，未写入任何文件")
        return
    target = args.output.resolve()
    if target == source or system == target or system in target.parents:
        parser.error("输出必须是系统目录以外的新副本，不能覆盖原件")
    # 排他创建，不能覆盖既有文件或符号链接。
    fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as file:
        file.write(output)
    print("已生成定向修复副本，原输入未修改:", target)
    print("这不证明当前故障由这些关联造成；写回系统前需核对受影响 Mac 的日志与备份。")


if __name__ == "__main__":
    main()
