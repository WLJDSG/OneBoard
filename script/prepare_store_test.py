"""Assemble an account-specific offline test kit in this worktree. Never switch users or launch the app."""
import argparse
import json
import os
import re
import time
import ssl
import hashlib
import plistlib
from pathlib import Path
import subprocess
import tempfile

from check_channels import CACHE, PLAN, audit, verify_probe

LAUNCHER = r'''#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
check_session() {
    if [[ "$(id -u)" != "@UID@" || "$(stat -f %u /dev/console)" != "$(id -u)" ]]; then
        echo "请使用创建测试副本的账户，并保持当前账户在前台。"
        exit 77
    fi
}
check_session
cd -P "$(dirname "$0")"
case "$PWD/" in
    "$HOME/"*) ;;
    *) echo "只允许在当前账户个人目录运行。"; exit 77 ;;
esac
app="$PWD/OneBoardStoreProbe.app"
[[ ! -L "$app" && -d "$app" ]]
[[ "$(stat -f %u "$app")" == "$(id -u)" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == invalid.oneboard.storeprobe ]]
codesign --verify --strict --deep "$app"
actual=$(codesign -dv --verbose=4 "$app" 2>&1 | awk -F= '/^CDHash=/{print $2}')
[[ "$actual" == "@CDHASH@" ]] || { echo "测试包签名摘要不符。"; exit 1; }
case "${1:-}" in
    --check) echo "签名与账户核对通过，未启动应用。"; exit 0 ;;
    --launch) ;;
    *) echo "默认不启动。请在空闲时通过 --launch 手动启动。"; exit 0 ;;
esac
if pgrep -u "$(id -u)" -x OneBoard >/dev/null; then
    echo "本账户已有 OneBoard 进程，取消启动。"
    exit 75
fi
check_session
open "$app"
'''

def development_identity():
    # Resolve exactly one existing local identity by certificate OU, never by display name.
    host = Path("/Applications/OneBoard.app")
    subprocess.run(["codesign", "--verify", "--strict", host], check=True)
    team = team_id(host)
    identities = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
    certificates = subprocess.check_output(["security", "find-certificate", "-a", "-c", "Apple Development", "-p"], text=True)
    candidates = set()
    for pem in re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", certificates, re.S):
        digest = hashlib.sha1(ssl.PEM_cert_to_DER_cert(pem)).hexdigest().upper()
        if not any(digest in line and "Apple Development:" in line for line in identities.splitlines()):
            continue
        subject = subprocess.check_output(["openssl", "x509", "-noout", "-subject", "-nameopt", "RFC2253"],
                                          input=pem, text=True)
        if re.search(r"(?:^|,)OU=" + re.escape(team) + r"(?:,|$)", subject.strip()):
            candidates.add(digest)
    if len(candidates) != 1:
        raise ValueError("未找到唯一同团队 Apple Development 身份，未改动证书")
    return candidates.pop(), team


def team_id(path):
    details = subprocess.check_output(["codesign", "-dv", "--verbose=4", path],
                                      stderr=subprocess.STDOUT, text=True)
    match = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", details, re.M)
    if not match:
        raise ValueError("无法核对开发团队")
    return match[1]


def build_test_copy(app, plan, stage):
    identity, team = development_identity()
    def sign(path, *options):
        subprocess.run(["codesign", "--force", "--timestamp=none", "--options", "runtime", "--sign",
                        identity, *options, path], check=True, timeout=30)
        if team_id(path) != team:
            raise ValueError("嵌套签名不匹配")
    loader = stage / "module-check"
    subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-parse-as-library",
                    "-target", os.uname().machine + "-apple-macosx15.0", "-module-cache-path", CACHE / "modules",
                    Path(__file__).parent / "tests/store_module_loading.swift", "-o", loader], check=True)
    sign(loader)
    copy = stage / "OneBoardTest" / app.name
    subprocess.run(["ditto", app, copy], check=True)
    modules = sorted((copy / "Contents/PlugIns").glob("*.bundle"))
    for module in modules:
        sign(module)
    rights = stage / "probe.entitlements"
    rights.write_bytes(plistlib.dumps({"com.apple.security." + k: True for k in plan["storeEntitlements"]}))
    sign(copy, "--entitlements", rights)
    verify_probe(copy, plan)
    subprocess.run(["nice", "-n", "10", loader, *modules], check=True, timeout=60)
    return copy


def prepare(source, wait):
    app = source.resolve(strict=True)
    if (source.is_symlink() or app.parent.parent != CACHE.resolve() or
            not app.parent.name.startswith("probe.") or app.name != "OneBoardStoreProbe.app"):
        raise ValueError("只接受本工作树的商店实验包")
    plan = json.loads(PLAN.read_text())
    issues = audit(plan)
    if issues:
        raise ValueError("\n".join(issues))
    verify_probe(app, plan)
    deadline = time.monotonic() + wait
    while subprocess.run(["pgrep", "-x", "xcodebuild|swift-build|swift-test|cargo|swift-frontend"],
                         stdout=subprocess.DEVNULL).returncode != 1:
        if time.monotonic() >= deadline:
            raise TimeoutError("另有构建，测试副本未生成")
        time.sleep(3)
    stage = Path(tempfile.mkdtemp(prefix="test-kit.", dir=CACHE))
    folder = stage / "OneBoardTest"
    folder.mkdir()
    copy = build_test_copy(app, plan, stage)
    details = subprocess.check_output(["codesign", "-dv", "--verbose=4", copy], stderr=subprocess.STDOUT, text=True)
    cdhash = next(line.split("=", 1)[1] for line in details.splitlines() if line.startswith("CDHash="))
    if len(cdhash) != 40 or not all(c in "0123456789abcdef" for c in cdhash):
        raise ValueError("无有效 CDHash")
    runner = folder / "Start.command"
    runner.write_text(LAUNCHER.replace("@CDHASH@", cdhash).replace("@UID@", str(os.getuid())))
    runner.chmod(0o700)
    subprocess.run(["bash", "-n", runner], check=True)
    for label, token in [("Document", "VISIBLE-BOARD-31"), ("Private Browsing", "EXCLUDED-BOARD-72")]:
        (folder / (label + ".html")).write_text(
            '<!doctype html><meta charset="utf-8"><title>' + label + '</title>'
            '<style>body{font:22px system-ui;margin:6%}p{padding:16px;border-bottom:1px solid #ddd}</style>'
            + "".join(f"<p>{i:03d}　{token}　{label}</p>" for i in range(1, 121)))
    (folder / "README.txt").write_text(
        "当前账户空闲时，在测试目录执行 ./Start.command --launch。默认不启动，不退出官网版。\n"
        "不要从其他账户直接打开 app。若系统拒绝启动，记录提示，不修改安全设置。\n"
        "1. 查看插件中心，核对 16 个模块和首次默认关闭。逐个开启测试项。\n"
        "2. 用两个独立浏览器窗口分别打开两个本地 HTML，测试外接鼠标反转、触控板透传和快捷键改绑。\n"
        "3. 测试屏幕记忆前关闭其他窗口，仅使用样本。允许采集后检查普通文档画面、OCR 与检索，\n"
        "   后台及前台的 EXCLUDED-BOARD-72 均应排除。标题标记用于测试排除规则，无痕模式需另验。\n"
        "4. 暂停、退出并确认停止采集，再恢复日常使用。只记录通过、失败及系统版本，不分享画面或个人数据。\n"
        f"实验包 CDHash {cdhash}\n")
    return folder

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--wait", type=int, default=0)
    args = parser.parse_args()
    print(prepare(args.app, args.wait))
