#!/bin/bash
# 解析原生插件 `.bundle` 的代码签名身份，供各插件 build.sh 复用。
# 用法：
#   source "$PLUGIN_DIR/../_SDK/resolve_codesign_identity.sh"
#   SIGN_IDENTITY="$(oneboard_resolve_codesign_identity "$REPO_DIR")"
#
# 优先级：
#   1. 显式传入的 ONEBOARD_CODESIGN_IDENTITY（含 "-" 用于测试）
#   2. 与 /Applications/OneBoard.app TeamIdentifier 一致且未吊销/过期的签名证书（Developer ID 优先）
#   3. 本机第一个可用且未吊销/过期的签名证书
#   4. 回退 "-"（ad-hoc）

oneboard_resolve_codesign_identity() {
    local repo_dir="${1:-}"
    if [ -n "${ONEBOARD_CODESIGN_IDENTITY:-}" ]; then
        printf '%s\n' "$ONEBOARD_CODESIGN_IDENTITY"
        return 0
    fi

    local installed_team_id=""
    if [ -d "/Applications/OneBoard.app" ]; then
        installed_team_id="$(/usr/bin/codesign -dv "/Applications/OneBoard.app" 2>&1 \
            | /usr/bin/awk -F= '/^TeamIdentifier=/ && $2 != "not set" && !done { print $2; done=1 }' || true)"
    fi

    local candidate_lines
    candidate_lines="$(
        {
            /usr/bin/security find-identity -v -p codesigning 2>/dev/null | /usr/bin/awk '/Developer ID Application/ { print $2 }'
            /usr/bin/security find-identity -v -p codesigning 2>/dev/null | /usr/bin/awk '/Apple Development/ { print $2 }'
        } | /usr/bin/awk 'NF && !seen[$0]++'
    )"

    local fallback_id=""
    local probe_dir=""
    if [ -n "$repo_dir" ] && [ -d "$repo_dir/.build-work" ]; then
        probe_dir="$repo_dir/.build-work"
    fi

    local candidate_id=""
    while IFS= read -r candidate_id; do
        [ -n "$candidate_id" ] || continue
        local probe_bin=""
        if [ -n "$probe_dir" ]; then
            probe_bin="$(mktemp "$probe_dir/plugin-sign-probe.XXXXXX" 2>/dev/null || mktemp /tmp/plugin-sign-probe.XXXXXX)"
        else
            probe_bin="$(mktemp /tmp/plugin-sign-probe.XXXXXX)"
        fi
        cp /usr/bin/true "$probe_bin"
        if /usr/bin/codesign --force --sign "$candidate_id" "$probe_bin" >/dev/null 2>&1; then
            local spctl_status=""
            spctl_status="$(/usr/sbin/spctl --assess --type execute -vv "$probe_bin" 2>&1 || true)"
            if ! printf '%s\n' "$spctl_status" | /usr/bin/grep -qE 'CSSMERR_TP_CERT_REVOKED|CSSMERR_TP_CERT_EXPIRED'; then
                local candidate_team=""
                candidate_team="$(/usr/bin/codesign -dv "$probe_bin" 2>&1 \
                    | /usr/bin/awk -F= '/^TeamIdentifier=/ && $2 != "not set" && !done { print $2; done=1 }' || true)"
                if [ -n "$installed_team_id" ] && [ "$candidate_team" = "$installed_team_id" ]; then
                    rm -f "$probe_bin"
                    printf '%s\n' "$candidate_id"
                    return 0
                fi
                if [ -z "$fallback_id" ]; then
                    fallback_id="$candidate_id"
                fi
            fi
        fi
        rm -f "$probe_bin"
    done <<< "$candidate_lines"

    printf '%s\n' "${fallback_id:--}"
}
