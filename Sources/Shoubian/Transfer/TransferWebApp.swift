import Foundation

/// 内嵌移动 H5 网页版快传资源（纯局域网零外部依赖，适配 iOS Safari、Android 浏览器与桌面浏览器）。
enum TransferWebApp {
    /// 品牌松青纸片 SVG 图标，供浏览器标签页与 iOS 主屏幕书签使用。
    static let iconSVG = #"""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">
      <rect width="128" height="128" rx="30" fill="#2E7D5B"/>
      <path d="M36 42c0-5.5 4.5-10 10-10h36c5.5 0 10 4.5 10 10v28L66 96H46c-5.5 0-10-4.5-10-10V42z" fill="#FFFFFF"/>
      <path d="M66 96V74c0-2.2 1.8-4 4-4h22L66 96z" fill="#C9E6D8"/>
    </svg>
    """#

    /// 完整单页移动 H5 快传应用，视觉对齐 Puar 快传 App（松青手作浅/深双色主题）。
    static let indexHTML = #"""
    <!DOCTYPE html>
    <html lang="zh-CN">
    <head>
      <meta charset="UTF-8">
      <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover">
      <meta name="apple-mobile-web-app-capable" content="yes">
      <meta name="apple-mobile-web-app-status-bar-style" content="default">
      <meta name="apple-mobile-web-app-title" content="Puar 快传">
      <meta name="theme-color" content="#F4F5F3" media="(prefers-color-scheme: light)">
      <meta name="theme-color" content="#161918" media="(prefers-color-scheme: dark)">
      <link rel="icon" type="image/svg+xml" href="/favicon.svg">
      <link rel="apple-touch-icon" href="/favicon.svg">
      <title>Puar 快传</title>
      <style>
        :root {
          --bg: #F4F5F3;
          --surface: #FFFFFF;
          --surface-soft: #EBF4EF;
          --stroke: #E1E6E2;
          --stroke-strong: #CDD5CF;
          --accent: #2E7D5B;
          --accent-ink: #FFFFFF;
          --text: #181C1A;
          --text-sub: #5E6A64;
          --danger: #C93B3B;
          --danger-soft: rgba(201, 59, 59, 0.10);
          --shadow: 0 2px 10px rgba(24, 28, 26, 0.04);
          --radius-card: 16px;
          --radius-btn: 12px;
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #161918;
            --surface: #1F2422;
            --surface-soft: rgba(76, 175, 130, 0.14);
            --stroke: #333B37;
            --stroke-strong: #45504A;
            --accent: #4CAF82;
            --accent-ink: #0E1A14;
            --text: #EEF2F0;
            --text-sub: #9AA6A0;
            --danger: #F26B6B;
            --danger-soft: rgba(242, 107, 107, 0.15);
            --shadow: 0 2px 12px rgba(0, 0, 0, 0.25);
          }
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        html, body {
          margin: 0;
          padding: 0;
          background: var(--bg);
          color: var(--text);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Helvetica Neue", sans-serif;
          min-height: 100%;
          overscroll-behavior-y: none;
        }
        body {
          display: flex;
          flex-direction: column;
          min-height: 100dvh;
        }
        .app-shell {
          width: 100%;
          max-width: 640px;
          margin: 0 auto;
          flex: 1;
          display: flex;
          flex-direction: column;
        }
        .topbar {
          position: sticky;
          top: 0;
          z-index: 20;
          background: var(--bg);
          padding: calc(12px + env(safe-area-inset-top)) 16px 10px;
          display: flex;
          align-items: center;
          gap: 10px;
        }
        .brand-dot {
          width: 34px;
          height: 34px;
          border-radius: 10px;
          background: var(--accent);
          color: var(--accent-ink);
          display: grid;
          place-items: center;
          flex-shrink: 0;
        }
        .topbar-info {
          flex: 1;
          min-width: 0;
        }
        .topbar-title-row {
          display: flex;
          align-items: center;
          gap: 6px;
        }
        .topbar-title {
          font-size: 17px;
          font-weight: 700;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .status-pill {
          display: inline-flex;
          align-items: center;
          gap: 4px;
          font-size: 11px;
          font-weight: 600;
          color: var(--accent);
          background: var(--surface-soft);
          padding: 2px 7px;
          border-radius: 999px;
          flex-shrink: 0;
        }
        .status-pill::before {
          content: "";
          width: 6px;
          height: 6px;
          border-radius: 50%;
          background: var(--accent);
        }
        .topbar-sub {
          font-size: 12px;
          color: var(--text-sub);
          margin-top: 2px;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .icon-btn {
          height: 34px;
          padding: 0 10px;
          border-radius: 10px;
          border: 1px solid var(--stroke);
          background: var(--surface);
          color: var(--text);
          font-size: 12.5px;
          font-weight: 500;
          display: inline-flex;
          align-items: center;
          gap: 5px;
          cursor: pointer;
          flex-shrink: 0;
        }
        .icon-btn:active { opacity: 0.72; transform: scale(0.98); }
        .main-content {
          flex: 1;
          padding: 6px 16px calc(92px + env(safe-area-inset-bottom));
          display: flex;
          flex-direction: column;
          gap: 12px;
        }
        .card {
          background: var(--surface);
          border: 1px solid var(--stroke);
          border-radius: var(--radius-card);
          padding: 16px;
          box-shadow: var(--shadow);
        }
        .banner {
          border-radius: 12px;
          padding: 10px 13px;
          font-size: 12.5px;
          line-height: 1.45;
          background: var(--surface-soft);
          color: var(--text);
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 10px;
        }
        .banner.error {
          background: var(--danger-soft);
          color: var(--danger);
        }
        .section-head {
          display: flex;
          align-items: center;
          justify-content: space-between;
          margin: 2px 2px 8px;
        }
        .section-title {
          font-size: 13px;
          font-weight: 600;
          color: var(--text-sub);
        }
        .text-btn {
          border: none;
          background: transparent;
          color: var(--accent);
          font-size: 13px;
          font-weight: 600;
          padding: 4px 6px;
          cursor: pointer;
        }
        .pair-wrap {
          margin: auto 0;
          padding: 20px 0 36px;
        }
        .pair-icon {
          width: 60px;
          height: 60px;
          border-radius: 18px;
          background: var(--surface-soft);
          color: var(--accent);
          display: grid;
          place-items: center;
          margin: 0 auto 14px;
        }
        .pair-title {
          text-align: center;
          font-size: 19px;
          font-weight: 700;
          margin: 0 0 6px;
        }
        .pair-desc {
          text-align: center;
          font-size: 13.5px;
          color: var(--text-sub);
          margin: 0 0 18px;
          line-height: 1.5;
        }
        .field {
          width: 100%;
          height: 44px;
          border-radius: 12px;
          border: 1px solid var(--stroke-strong);
          background: var(--bg);
          color: var(--text);
          padding: 0 14px;
          font-size: 15px;
          outline: none;
          margin-bottom: 12px;
        }
        .field:focus { border-color: var(--accent); }
        .field.code {
          text-align: center;
          letter-spacing: 5px;
          font-size: 20px;
          font-weight: 700;
          font-variant-numeric: tabular-nums;
        }
        textarea.field {
          height: 120px;
          padding: 12px 14px;
          resize: none;
          font-family: inherit;
          line-height: 1.5;
        }
        .btn {
          height: 46px;
          border-radius: var(--radius-btn);
          font-size: 15px;
          font-weight: 600;
          border: none;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          gap: 7px;
          cursor: pointer;
          transition: opacity 0.15s ease, transform 0.1s ease;
          width: 100%;
        }
        .btn:active { opacity: 0.82; transform: scale(0.985); }
        .btn:disabled { opacity: 0.5; cursor: not-allowed; }
        .btn-primary {
          background: var(--accent);
          color: var(--accent-ink);
        }
        .btn-outline {
          background: var(--surface);
          color: var(--text);
          border: 1px solid var(--stroke-strong);
        }
        .btn-sm {
          height: 34px;
          padding: 0 12px;
          font-size: 13px;
          width: auto;
          border-radius: 10px;
        }
        .outbox-card {
          background: var(--surface);
          border: 1.5px solid var(--accent);
          border-radius: var(--radius-card);
          padding: 14px;
        }
        .outbox-list, .task-list {
          display: flex;
          flex-direction: column;
          gap: 9px;
        }
        .item-row {
          background: var(--surface);
          border: 1px solid var(--stroke);
          border-radius: var(--radius-card);
          padding: 12px 14px;
        }
        .outbox-card .item-row {
          background: var(--bg);
          border-color: var(--stroke);
          padding: 10px 12px;
        }
        .row-top {
          display: flex;
          align-items: center;
          gap: 10px;
        }
        .file-badge {
          width: 34px;
          height: 34px;
          border-radius: 10px;
          background: var(--surface-soft);
          color: var(--accent);
          display: grid;
          place-items: center;
          flex-shrink: 0;
        }
        .row-main {
          flex: 1;
          min-width: 0;
        }
        .file-name {
          font-size: 14.5px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .file-meta {
          font-size: 12px;
          color: var(--text-sub);
          margin-top: 3px;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .file-meta.ok { color: var(--accent); }
        .file-meta.err { color: var(--danger); }
        .progress-track {
          height: 4px;
          border-radius: 999px;
          background: var(--stroke);
          margin-top: 9px;
          overflow: hidden;
        }
        .progress-fill {
          height: 100%;
          border-radius: 999px;
          background: var(--accent);
          width: 0%;
          transition: width 0.12s linear;
        }
        .empty-box {
          flex: 1;
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
          text-align: center;
          padding: 46px 24px;
          color: var(--text-sub);
        }
        .empty-circle {
          width: 64px;
          height: 64px;
          border-radius: 20px;
          background: var(--surface-soft);
          color: var(--accent);
          display: grid;
          place-items: center;
          margin-bottom: 14px;
        }
        .empty-title {
          font-size: 16px;
          font-weight: 600;
          color: var(--text);
          margin-bottom: 6px;
        }
        .empty-sub {
          font-size: 13px;
          line-height: 1.55;
          max-width: 300px;
        }
        .bottom-bar {
          position: fixed;
          left: 0;
          right: 0;
          bottom: 0;
          z-index: 25;
          background: color-mix(in srgb, var(--bg) 92%, transparent);
          backdrop-filter: blur(16px);
          -webkit-backdrop-filter: blur(16px);
          border-top: 1px solid var(--stroke);
          padding: 10px 16px calc(12px + env(safe-area-inset-bottom));
        }
        .bottom-inner {
          max-width: 640px;
          margin: 0 auto;
          display: grid;
          grid-template-columns: 1fr 1fr;
          gap: 10px;
        }
        .drop-overlay {
          position: fixed;
          inset: 0;
          z-index: 40;
          background: color-mix(in srgb, var(--accent) 18%, rgba(0, 0, 0, 0.35));
          backdrop-filter: blur(6px);
          display: none;
          align-items: center;
          justify-content: center;
          padding: 24px;
        }
        .drop-overlay.show { display: flex; }
        .drop-box {
          background: var(--surface);
          border: 2px dashed var(--accent);
          border-radius: 20px;
          padding: 36px 28px;
          text-align: center;
          font-size: 16px;
          font-weight: 600;
          color: var(--accent);
        }
        .modal-mask {
          position: fixed;
          inset: 0;
          z-index: 50;
          background: rgba(0, 0, 0, 0.42);
          display: none;
          align-items: flex-end;
          justify-content: center;
          padding: 12px;
        }
        .modal-mask.show { display: flex; }
        @media (min-width: 560px) {
          .modal-mask { align-items: center; }
        }
        .modal-card {
          width: 100%;
          max-width: 440px;
          background: var(--surface);
          border: 1px solid var(--stroke);
          border-radius: 20px;
          padding: 18px;
          box-shadow: 0 14px 36px rgba(0, 0, 0, 0.22);
        }
        .modal-title {
          font-size: 16px;
          font-weight: 700;
          margin: 0 0 12px;
        }
        .modal-actions {
          display: flex;
          gap: 10px;
          margin-top: 6px;
        }
        .toast {
          position: fixed;
          left: 50%;
          bottom: calc(82px + env(safe-area-inset-bottom));
          transform: translateX(-50%) translateY(16px);
          background: rgba(24, 28, 26, 0.92);
          color: #FFFFFF;
          padding: 10px 16px;
          border-radius: 999px;
          font-size: 13px;
          font-weight: 500;
          opacity: 0;
          pointer-events: none;
          transition: opacity 0.2s ease, transform 0.2s ease;
          z-index: 60;
          max-width: calc(100vw - 32px);
          text-align: center;
        }
        .toast.show {
          opacity: 1;
          transform: translateX(-50%) translateY(0);
        }
        .hidden { display: none !important; }
      </style>
    </head>
    <body>
      <div class="app-shell">
        <header class="topbar">
          <div class="brand-dot" aria-hidden="true">
            <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
              <path d="M7 16V4m0 0L3 8m4-4 4 4M17 8v12m0 0 4-4m-4 4-4-4"/>
            </svg>
          </div>
          <div class="topbar-info">
            <div class="topbar-title-row">
              <div id="computerName" class="topbar-title">Puar 快传</div>
              <span id="onlineBadge" class="status-pill hidden">已连接</span>
            </div>
            <div id="computerSub" class="topbar-sub">局域网网页快传 · 零安装直连</div>
          </div>
          <button id="btnText" class="icon-btn hidden" type="button" title="发送文字到电脑剪贴板">
            <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <path d="M4 6h16M4 12h10M4 18h7"/><path d="M17 15l4 3-4 3"/>
            </svg>
            <span>发文字</span>
          </button>
          <button id="btnRename" class="icon-btn hidden" type="button" title="修改本机名称">
            <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <path d="M12 20h9"/><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4Z"/>
            </svg>
          </button>
        </header>

        <main class="main-content">
          <div id="wechatTip" class="banner hidden">
            <span>微信内置浏览器可能限制大文件下载，建议点击右上角「在默认浏览器打开」获得最佳体验。</span>
          </div>
          <div id="errorBanner" class="banner error hidden"></div>

          <section id="pairView" class="pair-wrap hidden">
            <div class="card">
              <div class="pair-icon">
                <svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                  <rect x="3" y="4" width="18" height="12" rx="2"/><path d="M2 20h20"/>
                </svg>
              </div>
              <h1 id="pairTitle" class="pair-title">连接 Mac 电脑</h1>
              <p id="pairDesc" class="pair-desc">正在检查局域网连接状态…</p>
              <input id="deviceNameInput" class="field" type="text" maxlength="40" placeholder="本机名称（如：我的 iPhone）">
              <input id="passcodeInput" class="field code hidden" type="text" inputmode="numeric" maxlength="16" placeholder="输入电脑端连接密码" autocomplete="one-time-code">
              <button id="btnPair" class="btn btn-primary" type="button">立即连接</button>
            </div>
          </section>

          <section id="transferView" class="hidden" style="display:flex;flex-direction:column;gap:12px;flex:1;">
            <div id="outboxSection" class="outbox-card hidden">
              <div class="section-head" style="margin-top:0;">
                <span id="outboxTitle" class="section-title" style="color:var(--accent);">来自电脑的文件</span>
                <button id="btnDownloadAll" class="text-btn" type="button">全部保存</button>
              </div>
              <div id="outboxList" class="outbox-list"></div>
            </div>

            <div id="queueHeader" class="section-head hidden">
              <span id="queueTitle" class="section-title">传输记录</span>
              <button id="btnClearDone" class="text-btn hidden" type="button">清空已完成</button>
            </div>

            <div id="emptyState" class="empty-box">
              <div class="empty-circle">
                <svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                  <path d="M12 16V4m0 0-4 4m4-4 4 4"/><path d="M4 17v2a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-2"/>
                </svg>
              </div>
              <div class="empty-title">随时开始双向快传</div>
              <div class="empty-sub">点击下方按钮发送相册原图、视频或任意文件到电脑；电脑右键「快传到手机」的文件也会自动出现在这里。</div>
            </div>

            <div id="taskList" class="task-list"></div>
          </section>
        </main>
      </div>

      <div id="bottomBar" class="bottom-bar hidden">
        <div class="bottom-inner">
          <button id="btnPickMedia" class="btn btn-primary" type="button">
            <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <rect x="3" y="3" width="18" height="18" rx="3"/><circle cx="8.5" cy="8.5" r="1.5"/><path d="m21 15-5-5L5 21"/>
            </svg>
            <span>相册 / 视频</span>
          </button>
          <button id="btnPickFiles" class="btn btn-outline" type="button">
            <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <path d="M4 20h16a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.93a2 2 0 0 1-1.66-.9l-.82-1.2A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"/>
            </svg>
            <span>文件</span>
          </button>
        </div>
        <input id="inputMedia" type="file" accept="image/*,video/*" multiple class="hidden">
        <input id="inputFiles" type="file" multiple class="hidden">
      </div>

      <div id="dropOverlay" class="drop-overlay">
        <div class="drop-box">松手立即发送到电脑</div>
      </div>

      <div id="textModal" class="modal-mask">
        <div class="modal-card">
          <h2 class="modal-title">发送文字到电脑剪贴板</h2>
          <textarea id="sharedTextInput" class="field" placeholder="粘贴网址、验证码或任意文字片段…"></textarea>
          <div class="modal-actions">
            <button id="btnCancelText" class="btn btn-outline" type="button">取消</button>
            <button id="btnSendText" class="btn btn-primary" type="button">发送并复制</button>
          </div>
        </div>
      </div>

      <div id="renameModal" class="modal-mask">
        <div class="modal-card">
          <h2 class="modal-title">修改本机显示名称</h2>
          <input id="renameInput" class="field" type="text" maxlength="40" placeholder="例如：我的 iPhone">
          <div class="modal-actions">
            <button id="btnDisconnect" class="btn btn-outline" type="button" style="color:var(--danger);border-color:var(--danger-soft);">断开</button>
            <button id="btnCancelRename" class="btn btn-outline" type="button">取消</button>
            <button id="btnSaveRename" class="btn btn-primary" type="button">保存</button>
          </div>
        </div>
      </div>

      <div id="toast" class="toast"></div>

      <script>
        (() => {
          const $ = (id) => document.getElementById(id);
          const STORAGE_CLIENT_ID = "puar_web_client_id";
          const STORAGE_CLIENT_NAME = "puar_web_client_name";
          const STORAGE_TOKEN_PREFIX = "puar_web_token_";

          const state = {
            deviceId: "",
            deviceName: "Mac 电脑",
            requiresPasscode: true,
            saveDirName: "下载",
            token: "",
            clientId: "",
            clientName: "",
            tasks: [],
            outbox: [],
            uploading: false,
            pollTimer: null,
            idSeed: 0
          };

          function defaultDeviceName() {
            const ua = navigator.userAgent || "";
            if (/iPhone/i.test(ua)) return "iPhone 网页版";
            if (/iPad/i.test(ua)) return "iPad 网页版";
            if (/Android/i.test(ua)) return "Android 网页版";
            if (/Macintosh/i.test(ua)) return "Mac 浏览器";
            if (/Windows/i.test(ua)) return "Windows 浏览器";
            return "手机浏览器";
          }

          function loadIdentity() {
            let cid = localStorage.getItem(STORAGE_CLIENT_ID);
            if (!cid) {
              cid = "web-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2, 10);
              localStorage.setItem(STORAGE_CLIENT_ID, cid);
            }
            state.clientId = cid;
            let cname = localStorage.getItem(STORAGE_CLIENT_NAME);
            if (!cname) {
              cname = defaultDeviceName();
              localStorage.setItem(STORAGE_CLIENT_NAME, cname);
            }
            state.clientName = cname;
            $("deviceNameInput").value = cname;
          }

          function tokenKey(deviceId) {
            return STORAGE_TOKEN_PREFIX + (deviceId || "default");
          }

          function showToast(msg) {
            const el = $("toast");
            el.textContent = msg;
            el.classList.add("show");
            clearTimeout(showToast._t);
            showToast._t = setTimeout(() => el.classList.remove("show"), 2400);
          }

          function showError(msg) {
            const el = $("errorBanner");
            if (!msg) {
              el.classList.add("hidden");
              el.textContent = "";
              return;
            }
            el.textContent = msg;
            el.classList.remove("hidden");
          }

          function formatBytes(bytes) {
            if (!bytes || bytes < 1024) return (bytes || 0) + " B";
            const units = ["KB", "MB", "GB", "TB"];
            let val = bytes / 1024;
            let idx = 0;
            while (val >= 1024 && idx < units.length - 1) {
              val /= 1024;
              idx += 1;
            }
            return val.toFixed(val >= 100 ? 0 : 1) + " " + units[idx];
          }

          function formatSpeed(bps) {
            if (!bps || bps <= 1) return "计算中…";
            return formatBytes(Math.round(bps)) + "/s";
          }

          function escapeHtml(str) {
            return String(str).replace(/[&<>"']/g, (m) => ({
              "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;"
            }[m]));
          }

          async function apiJson(path, options = {}) {
            const resp = await fetch(path, options);
            const data = await resp.json().catch(() => ({}));
            if (!resp.ok || data.ok === false) {
              const err = new Error(data.error || ("请求失败 (" + resp.status + ")"));
              err.status = resp.status;
              throw err;
            }
            return data;
          }

          function enterPairView(reason) {
            stopPolling();
            $("transferView").classList.add("hidden");
            $("bottomBar").classList.add("hidden");
            $("onlineBadge").classList.add("hidden");
            $("btnText").classList.add("hidden");
            $("btnRename").classList.add("hidden");
            $("pairView").classList.remove("hidden");
            $("pairTitle").textContent = "连接到「" + state.deviceName + "」";
            $("pairDesc").textContent = state.requiresPasscode
              ? "输入电脑端 Puar「局域网快传」显示的连接密码，验证一次后自动记住本机。"
              : "当前电脑已开启免密直连，点击下方按钮立即开始快传。";
            $("passcodeInput").classList.toggle("hidden", !state.requiresPasscode);
            if (reason) showError(reason);
          }

          function enterTransferView() {
            showError("");
            $("pairView").classList.add("hidden");
            $("transferView").classList.remove("hidden");
            $("bottomBar").classList.remove("hidden");
            $("onlineBadge").classList.remove("hidden");
            $("btnText").classList.remove("hidden");
            $("btnRename").classList.remove("hidden");
            $("computerName").textContent = state.deviceName;
            $("computerSub").textContent = "保存至电脑「" + state.saveDirName + "」 · 本机：" + state.clientName;
            renderTasks();
            startPolling();
          }

          async function pairWithCode(qrCode) {
            const res = await apiJson("/api/pair", {
              method: "POST",
              headers: { "Content-Type": "application/json" },
              body: JSON.stringify({
                mode: "qr",
                qrCode,
                clientId: state.clientId,
                clientName: state.clientName
              })
            });
            state.token = res.token;
            state.deviceId = res.deviceId || state.deviceId;
            state.deviceName = res.deviceName || state.deviceName;
            state.saveDirName = res.saveDirName || "下载";
            localStorage.setItem(tokenKey(state.deviceId), state.token);
            try {
              window.history.replaceState({}, document.title, window.location.pathname);
            } catch (_) {}
            showToast("扫码配对成功");
            enterTransferView();
          }

          async function pairManually() {
            const btn = $("btnPair");
            const inputName = $("deviceNameInput").value.trim();
            if (inputName) {
              state.clientName = inputName.slice(0, 40);
              localStorage.setItem(STORAGE_CLIENT_NAME, state.clientName);
            }
            const passcode = $("passcodeInput").value.trim();
            if (state.requiresPasscode && !passcode) {
              showError("请输入电脑端显示的连接密码");
              $("passcodeInput").focus();
              return;
            }
            btn.disabled = true;
            btn.textContent = "正在连接…";
            showError("");
            try {
              const res = await apiJson("/api/pair", {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify({
                  mode: state.requiresPasscode ? "passcode" : "open",
                  passcode: state.requiresPasscode ? passcode : undefined,
                  clientId: state.clientId,
                  clientName: state.clientName
                })
              });
              state.token = res.token;
              state.deviceId = res.deviceId || state.deviceId;
              state.deviceName = res.deviceName || state.deviceName;
              state.saveDirName = res.saveDirName || "下载";
              localStorage.setItem(tokenKey(state.deviceId), state.token);
              showToast("已连接 " + state.deviceName);
              enterTransferView();
            } catch (e) {
              showError(e.message || "配对失败，请重试");
            } finally {
              btn.disabled = false;
              btn.textContent = "立即连接";
            }
          }

          async function bootstrap() {
            loadIdentity();
            if (/MicroMessenger/i.test(navigator.userAgent || "")) {
              $("wechatTip").classList.remove("hidden");
            }
            try {
              const info = await apiJson("/api/info");
              state.deviceId = info.deviceId || "";
              state.deviceName = info.deviceName || "Mac 电脑";
              state.requiresPasscode = info.requiresPasscode !== false;
              $("computerName").textContent = state.deviceName;
            } catch (e) {
              enterPairView("无法连接电脑快传服务，请确认与电脑在同一 Wi-Fi 下。");
              return;
            }

            const params = new URLSearchParams(window.location.search);
            const qrCode = (params.get("code") || "").trim();
            if (qrCode) {
              try {
                await pairWithCode(qrCode);
                return;
              } catch (e) {
                try { window.history.replaceState({}, document.title, window.location.pathname); } catch (_) {}
                enterPairView(e.message || "二维码已失效，请输入连接密码或重新扫码");
                return;
              }
            }

            const savedToken = localStorage.getItem(tokenKey(state.deviceId));
            if (savedToken) {
              try {
                const ping = await apiJson("/api/ping", {
                  headers: { "Authorization": "Bearer " + savedToken }
                });
                state.token = savedToken;
                state.deviceName = ping.deviceName || state.deviceName;
                state.saveDirName = ping.saveDirName || "下载";
                enterTransferView();
                return;
              } catch (_) {
                localStorage.removeItem(tokenKey(state.deviceId));
              }
            }

            if (!state.requiresPasscode) {
              await pairManually();
            } else {
              enterPairView();
            }
          }

          function enqueueFiles(fileList) {
            if (!fileList || !fileList.length) return;
            for (const file of Array.from(fileList)) {
              state.idSeed += 1;
              state.tasks.unshift({
                id: "t_" + state.idSeed,
                file,
                name: file.name || ("未命名_" + state.idSeed),
                size: file.size || 0,
                sent: 0,
                speed: 0,
                status: "queued",
                savedName: "",
                error: ""
              });
            }
            renderTasks();
            processUploadQueue();
          }

          function uploadSingleFile(task) {
            return new Promise((resolve, reject) => {
              const xhr = new XMLHttpRequest();
              const startedAt = Date.now();
              let lastPaint = 0;

              xhr.open("POST", "/api/upload", true);
              xhr.setRequestHeader("Authorization", "Bearer " + state.token);
              xhr.setRequestHeader("Content-Type", "application/octet-stream");
              xhr.setRequestHeader("X-File-Name", encodeURIComponent(task.name));
              xhr.setRequestHeader("X-File-Size", String(task.size));
              xhr.setRequestHeader("X-Device-Name", encodeURIComponent(state.clientName));

              xhr.upload.onprogress = (ev) => {
                if (!ev.lengthComputable) return;
                task.sent = ev.loaded;
                const now = Date.now();
                if (now - lastPaint >= 100 || ev.loaded >= ev.total) {
                  lastPaint = now;
                  const sec = Math.max(0.05, (now - startedAt) / 1000);
                  task.speed = ev.loaded / sec;
                  updateTaskProgressDom(task);
                }
              };

              xhr.onload = () => {
                let parsed = {};
                try { parsed = JSON.parse(xhr.responseText || "{}"); } catch (_) {}
                if (xhr.status === 200 && parsed.ok) {
                  resolve(parsed.savedName || task.name);
                } else if (xhr.status === 401) {
                  localStorage.removeItem(tokenKey(state.deviceId));
                  enterPairView("电脑端已移除此设备信任，请重新验证");
                  reject(new Error("凭证已失效"));
                } else {
                  reject(new Error(parsed.error || ("上传失败 (" + xhr.status + ")")));
                }
              };

              xhr.onerror = () => reject(new Error("网络连接中断，请检查局域网"));
              xhr.onabort = () => reject(new Error("上传已取消"));
              xhr.send(task.file);
            });
          }

          async function processUploadQueue() {
            if (state.uploading) return;
            state.uploading = true;
            try {
              while (true) {
                let next = null;
                for (let i = state.tasks.length - 1; i >= 0; i -= 1) {
                  if (state.tasks[i].status === "queued") {
                    next = state.tasks[i];
                    break;
                  }
                }
                if (!next) break;
                next.status = "uploading";
                next.sent = 0;
                next.speed = 0;
                next.error = "";
                renderTasks();
                try {
                  const savedName = await uploadSingleFile(next);
                  next.status = "done";
                  next.sent = next.size;
                  next.savedName = savedName;
                } catch (e) {
                  next.status = "failed";
                  next.error = e.message || "发送失败";
                }
                renderTasks();
              }
            } finally {
              state.uploading = false;
            }
          }

          function updateTaskProgressDom(task) {
            const pct = task.size > 0 ? Math.min(100, Math.round((task.sent / task.size) * 100)) : 0;
            const bar = document.getElementById("bar_" + task.id);
            const meta = document.getElementById("meta_" + task.id);
            if (bar) bar.style.width = pct + "%";
            if (meta) {
              meta.textContent = "发送中 · " + formatBytes(task.sent) + " / " + formatBytes(task.size) + " · " + formatSpeed(task.speed);
            }
          }

          function renderTasks() {
            const hasTasks = state.tasks.length > 0;
            const hasOutbox = state.outbox.length > 0;
            $("emptyState").classList.toggle("hidden", hasTasks || hasOutbox);
            $("queueHeader").classList.toggle("hidden", !hasTasks);
            const hasDone = state.tasks.some((t) => t.status === "done");
            $("btnClearDone").classList.toggle("hidden", !hasDone);
            $("queueTitle").textContent = "发送到电脑 (" + state.tasks.length + ")";

            const list = $("taskList");
            list.innerHTML = state.tasks.map((task) => {
              const pct = task.status === "done" ? 100 : (task.size > 0 ? Math.min(100, Math.round((task.sent / task.size) * 100)) : 0);
              let metaText = "";
              let metaClass = "file-meta";
              let rightHtml = "";
              if (task.status === "queued") {
                metaText = "等待发送 · " + formatBytes(task.size);
              } else if (task.status === "uploading") {
                metaText = "发送中 · " + formatBytes(task.sent) + " / " + formatBytes(task.size) + " · " + formatSpeed(task.speed);
                metaClass = "file-meta ok";
              } else if (task.status === "done") {
                metaText = "已保存到电脑 · " + formatBytes(task.size);
                metaClass = "file-meta ok";
                rightHtml = '<span style="color:var(--accent);font-weight:700;font-size:15px;">✓</span>';
              } else {
                metaText = task.error || "发送失败";
                metaClass = "file-meta err";
                rightHtml = '<button class="btn btn-outline btn-sm" data-retry="' + task.id + '" type="button">重试</button>';
              }
              const progressHtml = (task.status === "uploading" || task.status === "queued")
                ? '<div class="progress-track"><div id="bar_' + task.id + '" class="progress-fill" style="width:' + pct + '%;"></div></div>'
                : "";
              return (
                '<div class="item-row">' +
                  '<div class="row-top">' +
                    '<div class="file-badge" aria-hidden="true">' +
                      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                        '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><path d="M14 2v6h6"/>' +
                      '</svg>' +
                    '</div>' +
                    '<div class="row-main">' +
                      '<div class="file-name">' + escapeHtml(task.name) + '</div>' +
                      '<div id="meta_' + task.id + '" class="' + metaClass + '">' + escapeHtml(metaText) + '</div>' +
                    '</div>' +
                    rightHtml +
                  '</div>' +
                  progressHtml +
                '</div>'
              );
            }).join("");
          }

          function renderOutbox() {
            const hasOutbox = state.outbox.length > 0;
            $("outboxSection").classList.toggle("hidden", !hasOutbox);
            $("emptyState").classList.toggle("hidden", hasOutbox || state.tasks.length > 0);
            if (!hasOutbox) return;

            $("outboxTitle").textContent = "来自电脑的文件 (" + state.outbox.length + ")";
            $("outboxList").innerHTML = state.outbox.map((item) => (
              '<div class="item-row">' +
                '<div class="row-top">' +
                  '<div class="file-badge" aria-hidden="true">' +
                    '<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                      '<path d="M12 4v12m0 0-4-4m4 4 4-4"/><path d="M4 20h16"/>' +
                    '</svg>' +
                  '</div>' +
                  '<div class="row-main">' +
                    '<div class="file-name">' + escapeHtml(item.fileName) + '</div>' +
                    '<div class="file-meta">等待保存 · ' + escapeHtml(formatBytes(item.size)) + '</div>' +
                  '</div>' +
                  '<button class="btn btn-primary btn-sm" data-download="' + escapeHtml(item.id) + '" type="button">下载保存</button>' +
                '</div>' +
              '</div>'
            )).join("");
          }

          async function downloadOutboxItem(itemId) {
            const item = state.outbox.find((x) => x.id === itemId);
            if (!item) return;
            const url = "/api/outbox/download?id=" + encodeURIComponent(item.id) + "&token=" + encodeURIComponent(state.token);
            const anchor = document.createElement("a");
            anchor.href = url;
            anchor.download = item.fileName;
            document.body.appendChild(anchor);
            anchor.click();
            anchor.remove();
            showToast("正在下载「" + item.fileName + "」");
            setTimeout(async () => {
              try {
                await apiJson("/api/outbox/ack", {
                  method: "POST",
                  headers: {
                    "Authorization": "Bearer " + state.token,
                    "Content-Type": "application/json"
                  },
                  body: JSON.stringify({ id: item.id })
                });
                state.outbox = state.outbox.filter((x) => x.id !== item.id);
                renderOutbox();
              } catch (_) {}
            }, 900);
          }

          async function pollOutboxOnce() {
            if (!state.token) return;
            try {
              const res = await apiJson("/api/outbox", {
                headers: { "Authorization": "Bearer " + state.token }
              });
              const items = Array.isArray(res.items) ? res.items : [];
              const prevKey = state.outbox.map((i) => i.id).join(",");
              const nextKey = items.map((i) => i.id).join(",");
              if (prevKey !== nextKey) {
                state.outbox = items;
                renderOutbox();
                if (items.length > 0) showToast("收到电脑发来的 " + items.length + " 个文件");
              }
            } catch (e) {
              if (e.status === 401) {
                localStorage.removeItem(tokenKey(state.deviceId));
                enterPairView("电脑端已移除此设备信任，请重新连接");
              }
            }
          }

          function startPolling() {
            stopPolling();
            pollOutboxOnce();
            state.pollTimer = setInterval(pollOutboxOnce, 1500);
          }

          function stopPolling() {
            if (state.pollTimer) {
              clearInterval(state.pollTimer);
              state.pollTimer = null;
            }
          }

          async function sendSharedText() {
            const text = $("sharedTextInput").value;
            if (!text.trim()) {
              showToast("请输入要发送的文字");
              return;
            }
            const btn = $("btnSendText");
            btn.disabled = true;
            try {
              await apiJson("/api/text", {
                method: "POST",
                headers: {
                  "Authorization": "Bearer " + state.token,
                  "Content-Type": "application/json"
                },
                body: JSON.stringify({
                  text,
                  clientName: state.clientName
                })
              });
              $("sharedTextInput").value = "";
              $("textModal").classList.remove("show");
              showToast("已发送到电脑剪贴板");
            } catch (e) {
              showToast(e.message || "发送失败");
            } finally {
              btn.disabled = false;
            }
          }

          // 绑定所有交互事件。
          $("btnPair").addEventListener("click", pairManually);
          $("passcodeInput").addEventListener("keydown", (e) => {
            if (e.key === "Enter") pairManually();
          });
          $("btnPickMedia").addEventListener("click", () => $("inputMedia").click());
          $("btnPickFiles").addEventListener("click", () => $("inputFiles").click());
          $("inputMedia").addEventListener("change", (e) => {
            enqueueFiles(e.target.files);
            e.target.value = "";
          });
          $("inputFiles").addEventListener("change", (e) => {
            enqueueFiles(e.target.files);
            e.target.value = "";
          });
          $("btnClearDone").addEventListener("click", () => {
            state.tasks = state.tasks.filter((t) => t.status !== "done");
            renderTasks();
          });
          $("taskList").addEventListener("click", (e) => {
            const retryId = e.target.closest("[data-retry]")?.getAttribute("data-retry");
            if (!retryId) return;
            const target = state.tasks.find((t) => t.id === retryId);
            if (!target) return;
            target.status = "queued";
            target.sent = 0;
            target.error = "";
            renderTasks();
            processUploadQueue();
          });
          $("outboxList").addEventListener("click", (e) => {
            const itemId = e.target.closest("[data-download]")?.getAttribute("data-download");
            if (itemId) downloadOutboxItem(itemId);
          });
          $("btnDownloadAll").addEventListener("click", async () => {
            const snapshot = state.outbox.slice();
            for (const item of snapshot) {
              await downloadOutboxItem(item.id);
              await new Promise((r) => setTimeout(r, 350));
            }
          });

          $("btnText").addEventListener("click", () => {
            $("textModal").classList.add("show");
            setTimeout(() => $("sharedTextInput").focus(), 60);
          });
          $("btnCancelText").addEventListener("click", () => $("textModal").classList.remove("show"));
          $("btnSendText").addEventListener("click", sendSharedText);

          $("btnRename").addEventListener("click", () => {
            $("renameInput").value = state.clientName;
            $("renameModal").classList.add("show");
            setTimeout(() => $("renameInput").focus(), 60);
          });
          $("btnCancelRename").addEventListener("click", () => $("renameModal").classList.remove("show"));
          $("btnSaveRename").addEventListener("click", () => {
            const next = $("renameInput").value.trim().slice(0, 40);
            if (!next) return;
            state.clientName = next;
            localStorage.setItem(STORAGE_CLIENT_NAME, next);
            $("computerSub").textContent = "保存至电脑「" + state.saveDirName + "」 · 本机：" + state.clientName;
            $("renameModal").classList.remove("show");
            showToast("本机名称已更新");
          });
          $("btnDisconnect").addEventListener("click", () => {
            localStorage.removeItem(tokenKey(state.deviceId));
            state.token = "";
            $("renameModal").classList.remove("show");
            enterPairView();
          });

          // 支持平板或电脑浏览器拖拽文件上传。
          let dragDepth = 0;
          window.addEventListener("dragenter", (e) => {
            if (!state.token) return;
            e.preventDefault();
            dragDepth += 1;
            $("dropOverlay").classList.add("show");
          });
          window.addEventListener("dragover", (e) => {
            if (state.token) e.preventDefault();
          });
          window.addEventListener("dragleave", () => {
            dragDepth = Math.max(0, dragDepth - 1);
            if (dragDepth === 0) $("dropOverlay").classList.remove("show");
          });
          window.addEventListener("drop", (e) => {
            if (!state.token) return;
            e.preventDefault();
            dragDepth = 0;
            $("dropOverlay").classList.remove("show");
            if (e.dataTransfer?.files?.length) enqueueFiles(e.dataTransfer.files);
          });

          bootstrap();
        })();
      </script>
    </body>
    </html>
    """#
}
