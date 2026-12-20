"""Read remote component source evidence only. Do not build, sign, or read profiles."""
import json
from pathlib import Path
import sys


def inspect_remote(root):
    def read(relative):
        path = root / relative
        if path.resolve() != path or not path.is_file():
            raise ValueError(f"需要本地普通文件 {relative}")
        return path.read_text()

    manifest = json.loads(read("manifest.json"))
    if manifest.get("id") != "com.oneboard.plugin.remote-desktop":
        raise ValueError("远控插件标识不符")
    build = read("build.sh")
    capture = read("Engine/Mac/RemoteMacCapture.swift")
    target = read("Engine/Mac/RemoteMacTarget.swift")
    events = read("Engine/Mac/RemoteMacInput.swift")
    print("远控", manifest["version"], manifest["entry"], sorted(manifest["permissions"]))
    for title, source, tokens in (
            ("画面", capture, ["SCContentSharingPicker", "SCStream"]),
            ("目标", target, ["AXUIElement", "accepts(", "permits("]),
            ("输入", events, ["AXIsProcessTrusted", "CGPreflightPostEventAccess", "postToPid"]),
            ("装配", build, ["WebRTC.framework", "WorkerInvitation", "OneBoardRemote.app",
                            "CloudKit", "com.apple.security.app-sandbox", "--store-probe"])):
        print(title, " ".join(token + ("✓" if token in source else "未见") for token in tokens))
    issues = []
    if not all(t in capture for t in ("SCContentSharingPicker", "SCStream")):
        issues.append("需复核系统选屏与停流实现")
    if "AXUIElement" in target or "AXIsProcessTrusted" in events:
        issues.append("目标或输入依赖 AX，需验证商店独立路径")
    if "--store-probe" not in build or "com.apple.security.app-sandbox" not in build:
        issues.append("构建脚本未见商店入口或沙盒声明，需核对实际嵌套签名")
    return issues


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("需要远控插件目录")
    findings = inspect_remote(Path(sys.argv[1]).resolve())
    if findings:
        sys.exit("\n".join(findings))
    print("静态检查无上述阻断，实际签名、目标安全性和联调未验")
