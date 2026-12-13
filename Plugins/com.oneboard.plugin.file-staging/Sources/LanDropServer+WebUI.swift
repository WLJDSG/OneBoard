import Foundation

extension LanDropServer {
    // MARK: - 内嵌单文件移动端 H5

    nonisolated static func mobileHTMLPage(token: String) -> String {
        """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover" />
        <title>OneBoard 互传</title>
        <style>
        :root {
          color-scheme: light dark;
          --bg: #f2f2f7;
          --card: #ffffff;
          --fill: #f4f5f7;
          --ink: #111827;
          --sub: #6b7280;
          --bd: rgba(0,0,0,0.07);
          --acc: #007aff;
          --acc-soft: rgba(0,122,255,0.11);
          --ok: #34c759;
          --err: #ff3b30;
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #000000;
            --card: #1c1c1e;
            --fill: #2c2c2e;
            --ink: #f5f5f7;
            --sub: #98989f;
            --bd: rgba(255,255,255,0.10);
            --acc: #0a84ff;
            --acc-soft: rgba(10,132,255,0.16);
          }
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        body {
          margin: 0;
          padding: 16px 14px 32px;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
          background: var(--bg);
          color: var(--ink);
          -webkit-font-smoothing: antialiased;
        }
        .wrap { max-width: 460px; margin: 0 auto; display: flex; flex-direction: column; gap: 14px; }
        .topbar {
          display: flex; align-items: center; justify-content: space-between;
          padding: 4px 2px;
        }
        .brand { display: flex; align-items: center; gap: 8px; }
        .dot { width: 8px; height: 8px; border-radius: 50%; background: var(--ok); box-shadow: 0 0 0 3px rgba(52,199,89,0.18); }
        .dot.off { background: var(--sub); box-shadow: none; }
        .brand-title { font-size: 17px; font-weight: 700; letter-spacing: -0.3px; }
        .pill {
          font-size: 12px; font-weight: 600; font-variant-numeric: tabular-nums;
          padding: 5px 10px; border-radius: 999px;
          background: var(--card); border: 1px solid var(--bd); color: var(--sub);
        }
        .closed-banner {
          display: none; background: var(--card); border: 1px solid var(--bd);
          border-radius: 14px; padding: 14px; text-align: center;
          font-size: 13px; color: var(--sub);
        }
        .card {
          background: var(--card); border: 1px solid var(--bd);
          border-radius: 16px; padding: 14px;
          box-shadow: 0 1px 3px rgba(0,0,0,0.03);
        }
        .sec-head {
          display: flex; align-items: center; justify-content: space-between;
          margin-bottom: 10px;
        }
        .sec-title { font-size: 13px; font-weight: 600; color: var(--sub); }
        .chip-btn {
          border: 0; border-radius: 999px; padding: 5px 11px;
          font-size: 12px; font-weight: 600; cursor: pointer;
          background: var(--acc-soft); color: var(--acc); text-decoration: none;
        }
        .file-list { display: flex; flex-direction: column; gap: 8px; }
        .file-row {
          display: flex; align-items: center; gap: 10px;
          padding: 10px 12px; border-radius: 12px; background: var(--fill);
        }
        .file-meta { flex: 1; min-width: 0; }
        .file-name { font-size: 13.5px; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .file-size { font-size: 11.5px; color: var(--sub); margin-top: 2px; }
        .dl-btn {
          width: 32px; height: 32px; border-radius: 50%;
          display: flex; align-items: center; justify-content: center;
          background: var(--acc); color: #fff; text-decoration: none; flex-shrink: 0;
        }
        .shared-text-box {
          margin-top: 10px; padding: 11px 12px; border-radius: 12px; background: var(--fill);
        }
        pre {
          margin: 0; white-space: pre-wrap; word-break: break-word;
          font-family: inherit; font-size: 13.5px; line-height: 1.45;
          max-height: 160px; overflow: auto;
        }
        .pick-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
        .pick-tile {
          display: flex; flex-direction: column; align-items: center; justify-content: center;
          gap: 5px; padding: 16px 10px; border-radius: 14px;
          border: 1.5px dashed rgba(0,122,255,0.32);
          background: var(--acc-soft); cursor: pointer; text-align: center;
        }
        .drop-title { font-size: 13.5px; font-weight: 600; color: var(--acc); }
        .drop-sub { font-size: 11px; color: var(--sub); }
        .prog-wrap { margin-top: 10px; display: none; }
        .prog-track { height: 5px; border-radius: 99px; background: var(--fill); overflow: hidden; }
        .prog-bar { height: 100%; width: 0%; background: var(--acc); transition: width 0.12s linear; }
        .status-line { font-size: 12px; color: var(--sub); margin-top: 8px; min-height: 16px; }
        .status-line.err { color: var(--err); }
        .status-line.ok { color: var(--ok); }
        .compose {
          margin-top: 12px; display: flex; align-items: flex-end; gap: 8px;
          padding: 8px 8px 8px 12px; border-radius: 14px;
          background: var(--fill); border: 1px solid var(--bd);
        }
        textarea {
          flex: 1; border: 0; outline: none; background: transparent; color: var(--ink);
          font-family: inherit; font-size: 14px; line-height: 1.4;
          min-height: 22px; max-height: 110px; resize: none; padding: 3px 0;
        }
        .send-btn {
          width: 32px; height: 32px; border-radius: 50%; border: 0;
          background: var(--acc); color: #fff; cursor: pointer;
          display: flex; align-items: center; justify-content: center; flex-shrink: 0;
        }
        .empty-hint { font-size: 12.5px; color: var(--sub); padding: 4px 0; }
        </style>
        </head>
        <body>
        <div class="wrap">
          <div class="topbar">
            <div class="brand">
              <div class="dot" id="liveDot"></div>
              <div class="brand-title">OneBoard 互传</div>
            </div>
            <div class="pill" id="ttl">连接中…</div>
          </div>

          <div class="closed-banner" id="closedBanner">传输已结束 · 请在 Mac 上重新开启</div>

          <div class="card" id="fromMacCard" style="display:none">
            <div class="sec-head">
              <span class="sec-title">来自 Mac</span>
              <a class="chip-btn" id="zipBtn" style="display:none" href="/api/s/\(token)/zip">打包 ZIP</a>
            </div>
            <div class="file-list" id="fileList"></div>
            <div class="shared-text-box" id="textBox" style="display:none">
              <pre id="sharedText"></pre>
              <div style="margin-top:8px;display:flex;justify-content:space-between;align-items:center;">
                <span class="empty-hint" id="copyStatus"></span>
                <button class="chip-btn" onclick="copySharedText()">复制文本</button>
              </div>
            </div>
          </div>

          <div class="card" id="toMacCard">
            <div class="sec-head">
              <span class="sec-title">发给 Mac</span>
              <span style="font-size:11.5px;color:var(--sub)">原图无损直传</span>
            </div>
            <input type="file" id="mediaInput" accept="image/*,video/*" multiple style="display:none" onchange="uploadFiles(this)" />
            <input type="file" id="docInput" accept="application/*,text/*,.pdf,.zip,.rar,.7z,.tar,.gz,.doc,.docx,.xls,.xlsx,.ppt,.pptx,.txt,.md,.json,.yaml,.yml,.xml,.csv,.log,.apk,.ipa,.dmg,.mp3,.m4a,.wav" multiple style="display:none" onchange="uploadFiles(this)" />
            <div class="pick-grid">
              <label for="mediaInput" class="pick-tile">
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="color:var(--acc)">
                  <rect x="3" y="3" width="18" height="18" rx="2" ry="2"/><circle cx="8.5" cy="8.5" r="1.5"/><polyline points="21 15 16 10 5 21"/>
                </svg>
                <div class="drop-title">相册原图</div>
                <div class="drop-sub">照片 / 视频无损</div>
              </label>
              <label for="docInput" class="pick-tile">
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="color:var(--acc)">
                  <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="12" y1="18" x2="12" y2="12"/><polyline points="9 15 12 12 15 15"/>
                </svg>
                <div class="drop-title">本地文件</div>
                <div class="drop-sub">文档 / 压缩包 / 任意</div>
              </label>
            </div>
            <div class="prog-wrap" id="progBox">
              <div class="prog-track"><div class="prog-bar" id="progBar"></div></div>
            </div>
            <div class="status-line" id="uploadHint"></div>

            <div class="compose">
              <textarea id="sendText" rows="1" placeholder="发送文本到 Mac 剪贴板…"></textarea>
              <button class="send-btn" onclick="sendText()" aria-label="发送">
                <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round">
                  <line x1="12" y1="19" x2="12" y2="5"/><polyline points="5 12 12 5 19 12"/>
                </svg>
              </button>
            </div>
            <div class="status-line" id="textHint"></div>
          </div>
        </div>

        <script>
        const TOKEN = "\(token)";
        let currentSharedText = "";
        let sessionClosed = false;

        function formatBytes(bytes) {
          if (!bytes || bytes <= 0) return "0 B";
          const units = ["B", "KB", "MB", "GB"];
          const i = Math.min(units.length - 1, Math.floor(Math.log(bytes) / Math.log(1024)));
          const val = bytes / Math.pow(1024, i);
          return `${val >= 10 || i === 0 ? val.toFixed(0) : val.toFixed(1)} ${units[i]}`;
        }

        function markClosed() {
          sessionClosed = true;
          document.getElementById('liveDot').classList.add('off');
          document.getElementById('ttl').textContent = '已结束';
          document.getElementById('closedBanner').style.display = 'block';
          document.getElementById('toMacCard').style.opacity = '0.5';
          document.getElementById('toMacCard').style.pointerEvents = 'none';
        }

        async function loadManifest() {
          if (sessionClosed) return;
          try {
            const res = await fetch(`/api/s/${TOKEN}/manifest`, { cache: 'no-store' });
            if (!res.ok) { markClosed(); return; }
            const data = await res.json();
            const m = Math.floor(data.remainingSeconds / 60);
            const s = String(data.remainingSeconds % 60).padStart(2, '0');
            document.getElementById('ttl').textContent = `${m}:${s}`;

            const hasFiles = data.files && data.files.length > 0;
            const hasText = Boolean(data.text);
            document.getElementById('fromMacCard').style.display = (hasFiles || hasText) ? 'block' : 'none';

            const listEl = document.getElementById('fileList');
            listEl.innerHTML = '';
            if (hasFiles) {
              document.getElementById('zipBtn').style.display = data.files.length > 1 ? 'inline-block' : 'none';
              data.files.forEach(f => {
                const row = document.createElement('div');
                row.className = 'file-row';
                const meta = document.createElement('div');
                meta.className = 'file-meta';
                const name = document.createElement('div');
                name.className = 'file-name';
                name.textContent = f.name;
                const size = document.createElement('div');
                size.className = 'file-size';
                size.textContent = formatBytes(f.size);
                meta.appendChild(name);
                meta.appendChild(size);

                const a = document.createElement('a');
                a.className = 'dl-btn';
                a.href = `/api/s/${TOKEN}/file/${encodeURIComponent(f.id)}`;
                a.setAttribute('aria-label', '下载');
                a.innerHTML = '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/></svg>';
                row.appendChild(meta);
                row.appendChild(a);
                listEl.appendChild(row);
              });
            }
            if (hasText) {
              currentSharedText = data.text;
              document.getElementById('sharedText').textContent = data.text;
              document.getElementById('textBox').style.display = 'block';
            } else {
              document.getElementById('textBox').style.display = 'none';
            }
          } catch (_) {
            markClosed();
          }
        }

        async function copySharedText() {
          if (!currentSharedText) return;
          const st = document.getElementById('copyStatus');
          try {
            if (navigator.clipboard && navigator.clipboard.writeText) {
              await navigator.clipboard.writeText(currentSharedText);
              st.textContent = '已复制';
              return;
            }
          } catch (_) {}
          const ta = document.createElement('textarea');
          ta.value = currentSharedText;
          ta.style.position = 'fixed';
          ta.style.opacity = '0';
          document.body.appendChild(ta);
          ta.focus();
          ta.select();
          ta.setSelectionRange(0, ta.value.length);
          document.execCommand('copy');
          document.body.removeChild(ta);
          st.textContent = '已复制';
        }

        async function uploadFiles(input) {
          const files = input.files;
          if (!files || files.length === 0) return;
          const progBox = document.getElementById('progBox');
          const progBar = document.getElementById('progBar');
          const hint = document.getElementById('uploadHint');
          hint.className = 'status-line';
          progBox.style.display = 'block';
          progBar.style.width = '0%';

          try {
            for (let i = 0; i < files.length; i++) {
              const file = files[i];
              await new Promise((resolve, reject) => {
                const xhr = new XMLHttpRequest();
                xhr.open('POST', `/api/s/${TOKEN}/upload?name=${encodeURIComponent(file.name)}`);
                xhr.setRequestHeader('Content-Type', 'application/octet-stream');
                xhr.upload.onprogress = e => {
                  if (e.lengthComputable) {
                    const pct = Math.round((e.loaded / e.total) * 100);
                    progBar.style.width = pct + '%';
                    hint.textContent = `正在上传 (${i + 1}/${files.length}) ${file.name} · ${pct}%`;
                  }
                };
                xhr.onload = () => xhr.status < 300 ? resolve() : reject(new Error(`HTTP ${xhr.status}`));
                xhr.onerror = () => reject(new Error('网络断开'));
                xhr.send(file);
              });
            }
            progBar.style.width = '100%';
            hint.className = 'status-line ok';
            hint.textContent = `已无损发送 ${files.length} 个文件到 Mac`;
          } catch (err) {
            hint.className = 'status-line err';
            hint.textContent = `发送失败：${err && err.message ? err.message : '连接已关闭'}`;
          } finally {
            input.value = '';
          }
        }

        async function sendText() {
          const el = document.getElementById('sendText');
          const hint = document.getElementById('textHint');
          const val = el.value;
          if (!val.trim()) return;
          hint.className = 'status-line';
          try {
            const res = await fetch(`/api/s/${TOKEN}/text`, {
              method: 'POST',
              headers: { 'Content-Type': 'text/plain; charset=utf-8' },
              body: val
            });
            if (res.ok) {
              el.value = '';
              hint.className = 'status-line ok';
              hint.textContent = '已发送到 Mac 剪贴板';
            } else {
              hint.className = 'status-line err';
              hint.textContent = '发送失败（会话可能已关闭）';
            }
          } catch (_) {
            hint.className = 'status-line err';
            hint.textContent = '连接已断开';
          }
        }

        loadManifest();
        setInterval(loadManifest, 3000);
        </script>
        </body>
        </html>
        """
    }
}
