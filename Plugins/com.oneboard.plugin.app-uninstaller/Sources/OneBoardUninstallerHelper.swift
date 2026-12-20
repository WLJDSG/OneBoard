import Foundation
import LocalAuthentication
import os

private let helperLogger = Logger(subsystem: "com.oneboard.mac", category: "AppUninstaller")

/// 独立受限的特权 Helper，参照网关 Helper 架构：
/// 首次安装时通过系统管理员密码框写入 `/usr/local/bin/oneboard-uninstaller-helper` 与 sudoers；
/// 之后每次清理系统级残留或重置受限 TCC 授权时，先由 `LAContext` 完成 Touch ID / 登录密码校验，
/// 再由 Helper 在严格白名单范围内免密执行。
enum OneBoardUninstallerHelper {
    static let helperPath = "/usr/local/bin/oneboard-uninstaller-helper"
    static let sudoersPath = "/etc/sudoers.d/oneboard-uninstaller"
    static let versionMarker = "ONEBOARD_UNINSTALLER_HELPER_VERSION=1"

    static func isInstalled(fileManager: FileManager = .default) -> Bool {
        guard fileManager.isExecutableFile(atPath: helperPath),
              fileManager.fileExists(atPath: sudoersPath),
              let script = try? String(contentsOfFile: helperPath, encoding: .utf8),
              isCurrentHelperScript(script) else {
            return false
        }
        return PluginProcessRunner.run(
            executablePath: "/usr/bin/sudo",
            arguments: ["-n", "-l", helperPath],
            timeout: 3
        ).exitCode == 0
    }

    static func isCurrentHelperScript(_ script: String) -> Bool {
        script.contains(versionMarker)
    }

    /// 必须在非主线程调用：触发 macOS 原生 Touch ID（不可用时自动回退 Mac 登录密码）。
    static func authenticateUser(reason: String) -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            helperLogger.warning("[OneBoardUninstallerHelper] 设备身份验证不可用: \(error?.localizedDescription ?? "unknown")")
            return false
        }
        let semaphore = DispatchSemaphore(value: 0)
        var ok = false
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, evalError in
            ok = success
            if !success, let evalError {
                helperLogger.info("[OneBoardUninstallerHelper] 身份验证未通过: \(evalError.localizedDescription)")
            }
            semaphore.signal()
        }
        semaphore.wait()
        return ok
    }

    static func install() -> Bool {
        let script = installShellScript()
        let appleScript = "do shell script \(appleScriptQuoted(script)) with administrator privileges"
        let result = PluginProcessRunner.run(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", appleScript],
            timeout: 45
        )
        if result.exitCode != 0 {
            helperLogger.warning("[OneBoardUninstallerHelper] 安装 Helper 取消或失败 exit=\(result.exitCode)")
            return false
        }
        return isInstalled()
    }

    static func uninstall() -> Bool {
        let result = PluginProcessRunner.run(
            executablePath: "/usr/bin/sudo",
            arguments: ["-n", helperPath, "--uninstall"],
            timeout: 6
        )
        if result.exitCode != 0 {
            helperLogger.warning("[OneBoardUninstallerHelper] 卸载 Helper 失败 exit=\(result.exitCode)")
            return false
        }
        return true
    }

    static func resetTCC(services: [String], bundleID: String) -> Set<String> {
        var succeeded = Set<String>()
        for service in services {
            let result = PluginProcessRunner.run(
                executablePath: "/usr/bin/sudo",
                arguments: ["-n", helperPath, "--reset-tcc", service, bundleID],
                timeout: 8
            )
            if result.exitCode == 0 {
                succeeded.insert(service)
            } else {
                // 部分 macOS 版本要求在当前用户会话执行 tccutil reset，回退尝试一次。
                let fallback = PluginProcessRunner.run(
                    executablePath: "/usr/bin/tccutil",
                    arguments: ["reset", service, bundleID],
                    timeout: 6
                )
                if fallback.exitCode == 0 {
                    succeeded.insert(service)
                } else {
                    helperLogger.warning("[OneBoardUninstallerHelper] 重置 \(service) 失败 helperExit=\(result.exitCode) userExit=\(fallback.exitCode)")
                }
            }
        }
        return succeeded
    }

    static func trashSystemFile(path: String, trashDir: String, uid: uid_t, gid: gid_t, suffix: String) -> Bool {
        let result = PluginProcessRunner.run(
            executablePath: "/usr/bin/sudo",
            arguments: ["-n", helperPath, "--trash-system-file", path, trashDir, String(uid), String(gid), suffix],
            timeout: 10
        )
        if result.exitCode != 0 {
            helperLogger.warning("[OneBoardUninstallerHelper] 移入废纸篓失败 \(path) exit=\(result.exitCode)")
            return false
        }
        return true
    }

    private static func installShellScript() -> String {
        let sudoers = "\(NSUserName()) ALL=(root) NOPASSWD: \(helperPath)\n"
        return [
            "/bin/mkdir -p /usr/local/bin",
            "/usr/bin/printf %s \(shellSingleQuoted(helperBody)) > \(shellSingleQuoted(helperPath))",
            "/bin/chmod 755 \(shellSingleQuoted(helperPath))",
            "/usr/bin/printf %s \(shellSingleQuoted(sudoers)) > \(shellSingleQuoted(sudoersPath))",
            "/bin/chmod 440 \(shellSingleQuoted(sudoersPath))",
        ].joined(separator: "; ")
    }

    private static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptQuoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static let helperBody = """
#!/bin/sh
set -eu
ONEBOARD_UNINSTALLER_HELPER_VERSION=1

if [ "$#" -lt 1 ]; then
  echo "Missing command" >&2
  exit 2
fi

case "$1" in
  --uninstall)
    /bin/rm -f "/etc/sudoers.d/oneboard-uninstaller"
    /bin/rm -f "$0"
    exit 0
    ;;
  --reset-tcc)
    [ "$#" -eq 3 ] || { echo "Usage: --reset-tcc SERVICE BUNDLE_ID" >&2; exit 2; }
    SERVICE="$2"
    BUNDLE_ID="$3"
    case "$SERVICE" in
      Accessibility|ScreenCapture|SystemPolicyAllFiles|ListenEvent|PostEvent) ;;
      *) echo "Disallowed TCC service: $SERVICE" >&2; exit 3 ;;
    esac
    case "$BUNDLE_ID" in
      *.*) ;;
      *) echo "Invalid bundle ID: $BUNDLE_ID" >&2; exit 3 ;;
    esac
    if ! /usr/bin/printf '%s' "$BUNDLE_ID" | /usr/bin/grep -Eq '^[A-Za-z0-9._-]+$'; then
      echo "Invalid bundle ID characters: $BUNDLE_ID" >&2
      exit 3
    fi
    LOWER_ID="$(/usr/bin/printf '%s' "$BUNDLE_ID" | /usr/bin/tr '[:upper:]' '[:lower:]')"
    case "$LOWER_ID" in
      com.apple.*|com.oneboard.*) echo "Protected bundle ID: $BUNDLE_ID" >&2; exit 3 ;;
    esac
    /usr/bin/tccutil reset "$SERVICE" "$BUNDLE_ID"
    exit 0
    ;;
  --trash-system-file)
    [ "$#" -eq 6 ] || { echo "Usage: --trash-system-file SRC TRASH_DIR UID GID SUFFIX" >&2; exit 2; }
    SRC="$2"
    TRASH_DIR="$3"
    TARGET_UID="$4"
    TARGET_GID="$5"
    SUFFIX="$6"
    case "$SRC" in
      *..*) echo "Path traversal rejected: $SRC" >&2; exit 3 ;;
      "/Library/Application Support/"*|"/Library/Caches/"*|"/Library/Preferences/"*|"/Library/LaunchAgents/"*|"/Library/LaunchDaemons/"*|"/Library/Services/"*|"/Library/QuickLook/"*|"/Library/Spotlight/"*|"/Library/PreferencePanes/"*|"/Library/Contextual Menu Items/"*) ;;
      *) echo "Disallowed path: $SRC" >&2; exit 3 ;;
    esac
    case "$TRASH_DIR" in
      *..*) echo "Invalid trash dir: $TRASH_DIR" >&2; exit 3 ;;
      /Users/*/.Trash) ;;
      *) echo "Disallowed trash dir: $TRASH_DIR" >&2; exit 3 ;;
    esac
    /usr/bin/printf '%s' "$TARGET_UID" | /usr/bin/grep -Eq '^[0-9]+$' || { echo "Invalid UID" >&2; exit 3; }
    /usr/bin/printf '%s' "$TARGET_GID" | /usr/bin/grep -Eq '^[0-9]+$' || { echo "Invalid GID" >&2; exit 3; }
    /usr/bin/printf '%s' "$SUFFIX" | /usr/bin/grep -Eq '^[A-Za-z0-9._-]+$' || { echo "Invalid suffix" >&2; exit 3; }
    if [ ! -e "$SRC" ]; then
      exit 0
    fi
    case "$SRC" in
      /Library/LaunchAgents/*.plist|/Library/LaunchDaemons/*.plist)
        /bin/launchctl bootout system "$SRC" >/dev/null 2>&1 || true
        ;;
    esac
    BASE="$(/usr/bin/basename "$SRC")"
    DST="${TRASH_DIR}/${BASE}.${SUFFIX}"
    /bin/mv -f "$SRC" "$DST"
    /usr/sbin/chown -R "${TARGET_UID}:${TARGET_GID}" "$DST" >/dev/null 2>&1 || true
    exit 0
    ;;
  *)
    echo "Unknown command: $1" >&2
    exit 2
    ;;
esac
"""
}
