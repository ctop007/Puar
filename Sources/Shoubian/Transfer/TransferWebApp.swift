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
      <meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover">
      <meta name="referrer" content="no-referrer">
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
        .status-pill.offline { color: var(--danger); background: var(--danger-soft); }
        .status-pill::before {
          content: "";
          width: 6px;
          height: 6px;
          border-radius: 50%;
          background: currentColor;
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
          min-height: 40px;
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
          flex-wrap: wrap;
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
          min-height: 40px;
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
          overflow-wrap: anywhere;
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
          font-size: 16px;
          outline: none;
          margin-bottom: 12px;
        }
        .field:focus { border-color: var(--accent); }
        .field.code {
          text-align: center;
          letter-spacing: 2px;
          font-size: 18px;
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
          height: 40px;
          flex-shrink: 0;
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
        .file-meta.err { color: var(--danger); white-space: normal; overflow-wrap: anywhere; }
        .row-actions {
          display: flex;
          align-items: center;
          justify-content: flex-end;
          gap: 8px;
          margin-top: 6px;
        }
        .file-name, .file-meta { font-variant-numeric: tabular-nums; }
        .file-name { cursor: default; }
        .file-name:focus { white-space: normal; overflow-wrap: anywhere; }
        .row-main { overflow: hidden; }
        .row-top .text-btn, .row-top .btn { flex-shrink: 0; }
        .row-top .text-btn { color: var(--text-sub); }
        .outbox-card .item-row { border: 0; border-radius: 12px; }
        .outbox-card .file-meta { white-space: normal; }
        .btn:focus-visible, .icon-btn:focus-visible, .text-btn:focus-visible {
          outline: 2px solid var(--accent); outline-offset: 2px;
        }
        @media (max-width: 380px) {
          .topbar { gap: 6px; }
          .topbar .brand-dot { display: none; }
          .item-row, .outbox-card { padding: 10px; }
          .row-top { gap: 7px; }
          .btn-sm { padding: 0 9px; }
          .file-badge { width: 30px; height: 30px; }
        }
        @media (prefers-reduced-motion: reduce) {
          * { transition: none !important; }
        }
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
          max-height: calc(100dvh - 32px - env(safe-area-inset-bottom));
          margin-bottom: env(safe-area-inset-bottom);
          overflow-y: auto;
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
          overflow-wrap: anywhere;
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
            <div id="computerSub" class="topbar-sub">正在连接…</div>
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
            <span>大文件下载受限时，请用系统浏览器打开。</span>
          </div>
          <div id="errorBanner" class="banner error hidden" role="alert"></div>
          <div id="connectionBanner" class="banner error hidden" role="status">
            <span>电脑连接已中断，正在重连…</span>
            <button id="btnReconnect" type="button" class="text-btn">重试</button>
          </div>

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
              <input id="passcodeInput" class="field code hidden" type="password" aria-label="连接密码" maxlength="16" placeholder="输入电脑端连接密码" autocomplete="one-time-code">
              <button id="btnPair" class="btn btn-primary" type="button">立即连接</button>
            </div>
          </section>

          <section id="transferView" class="hidden" style="display:flex;flex-direction:column;gap:12px;flex:1;">
            <div id="outboxSection" class="outbox-card hidden">
              <div class="section-head" style="margin-top:0;">
                <span id="outboxTitle" class="section-title" style="color:var(--accent);">来自电脑的文件</span>
                <button id="btnDownloadAll" class="text-btn" type="button">全部下载</button>
                <button id="btnAckAll" class="text-btn hidden" type="button">全部已收到</button>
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
              <div class="empty-title">选择文件发到电脑</div>
              <div class="empty-sub">电脑发来的文件也会显示在这里</div>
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

      <div id="textModal" class="modal-mask" role="dialog" aria-modal="true" aria-label="发送文字">
        <div class="modal-card">
          <h2 class="modal-title">发送文字到电脑剪贴板</h2>
          <textarea id="sharedTextInput" class="field" placeholder="粘贴网址、验证码或任意文字片段…"></textarea>
          <div class="modal-actions">
            <button id="btnCancelText" class="btn btn-outline" type="button">取消</button>
            <button id="btnSendText" class="btn btn-primary" type="button">发送并复制</button>
          </div>
        </div>
      </div>

      <div id="renameModal" class="modal-mask" role="dialog" aria-modal="true" aria-label="修改本机显示名称">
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

      <div id="toast" class="toast" role="status"></div>

      <script>
        (() => {
          const $ = (id) => document.getElementById(id);
          const STORAGE_CLIENT_ID = "puar_web_client_id";
          const STORAGE_CLIENT_NAME = "puar_web_client_name";
          const STORAGE_TOKEN_PREFIX = "puar_web_token_";

          // 隐私浏览器可能禁用存储，仍允许本次扫码和传输。
          const storage = {
            getItem(key) { try { return localStorage.getItem(key); } catch (_) { return null; } },
            setItem(key, value) { try { localStorage.setItem(key, value); } catch (_) {} },
            removeItem(key) { try { localStorage.removeItem(key); } catch (_) {} }
          };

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
            polling: null,
            receiptVersion: 0,
            session: 0,
            offline: false,
            activeRequest: null,
            opening: new Map(),
            confirming: new Set(),
            idSeed: 0
          };

          function uploadID() {
            const bytes = crypto.getRandomValues(new Uint8Array(16));
            bytes[6] = (bytes[6] & 15) | 64;
            bytes[8] = (bytes[8] & 63) | 128;
            const hex = Array.from(bytes, n => n.toString(16).padStart(2, "0")).join("");
            return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join("-");
          }

          function verifyComputer(info) {
            if (!info.deviceId || (state.deviceId && info.deviceId !== state.deviceId)) {
              throw new Error("电脑地址已变化，请重新扫描原电脑的二维码");
            }
          }

          function acceptPair(res) {
            verifyComputer(res);
            if (!res.token) throw new Error("连接信息不完整，请重新配对");
            state.token = res.token;
            state.deviceId = res.deviceId;
            state.deviceName = res.deviceName || state.deviceName;
            state.saveDirName = res.saveDirName || "下载";
            updateClientName(res.clientName || state.clientName);
            storage.setItem(tokenKey(state.deviceId), state.token);
          }

          function updateClientName(name) {
            state.clientName = name;
            $("deviceNameInput").value = name;
            storage.setItem(STORAGE_CLIENT_NAME, name);
            $("computerSub").textContent = "保存至电脑「" + state.saveDirName + "」 · 本机：" + name;
          }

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
            let cid = storage.getItem(STORAGE_CLIENT_ID);
            if (!cid) {
              cid = "web-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2, 10);
              storage.setItem(STORAGE_CLIENT_ID, cid);
            }
            state.clientId = cid;
            let cname = storage.getItem(STORAGE_CLIENT_NAME);
            if (!cname) {
              cname = defaultDeviceName();
              storage.setItem(STORAGE_CLIENT_NAME, cname);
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
            const controller = new AbortController();
            const timeout = setTimeout(() => controller.abort(), 6000);
            try {
              const resp = await fetch(path, { ...options, redirect: "error", signal: controller.signal });
              const data = await resp.json().catch(() => ({}));
              if (!resp.ok || data.ok !== true) {
                const err = new Error(data.error || ("请求失败 (" + resp.status + ")"));
                err.status = resp.status;
                throw err;
              }
              return data;
            } catch (e) {
              if (e.status) throw e;
              throw new Error("无法连接电脑，请检查 Wi-Fi 并重试");
            } finally {
              clearTimeout(timeout);
            }
          }

          function setOffline(offline) {
            state.offline = offline;
            $("onlineBadge").textContent = offline ? "重连中" : "已连接";
            $("onlineBadge").classList.toggle("offline", offline);
            $("connectionBanner").classList.toggle("hidden", !offline);
          }

          function enterPairView(reason) {
            stopPolling();
            state.session += 1;
            if (state.token) storage.removeItem(tokenKey(state.deviceId));
            state.token = "";
            state.activeRequest?.abort();
            state.outbox = [];
            state.opening.forEach((timer) => clearTimeout(timer));
            state.opening.clear();
            state.confirming.clear();
            setOffline(false);
            $("textModal").classList.remove("show");
            $("renameModal").classList.remove("show");
            $("passcodeInput").value = "";
            $("computerSub").textContent = "等待配对";
            renderOutbox();
            $("transferView").classList.add("hidden");
            $("bottomBar").classList.add("hidden");
            $("onlineBadge").classList.add("hidden");
            $("btnText").classList.add("hidden");
            $("btnRename").classList.add("hidden");
            $("pairView").classList.remove("hidden");
            $("pairTitle").textContent = "连接到「" + state.deviceName + "」";
            $("pairDesc").textContent = state.requiresPasscode
              ? "密码在电脑的「局域网快传」页面"
              : "这台电脑允许免密连接";
            $("passcodeInput").classList.toggle("hidden", !state.requiresPasscode);
            showError(reason || "");
          }

          function enterTransferView() {
            state.session += 1;
            $("passcodeInput").value = "";
            setOffline(false);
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
            processUploadQueue();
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
            acceptPair(res);
            showToast("扫码配对成功");
            enterTransferView();
          }

          async function pairManually() {
            const btn = $("btnPair");
            if (btn.disabled) return;
            const inputName = $("deviceNameInput").value.trim();
            if (inputName) {
              state.clientName = inputName.slice(0, 40);
              storage.setItem(STORAGE_CLIENT_NAME, state.clientName);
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
              const info = await apiJson("/api/info");
              verifyComputer(info);
              state.deviceId = info.deviceId;
              if ((info.requiresPasscode !== false) !== state.requiresPasscode) {
                state.requiresPasscode = info.requiresPasscode !== false;
                state.deviceName = info.deviceName || state.deviceName;
                enterPairView("连接方式已变更，请确认后重试");
                return;
              }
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
              acceptPair(res);
              showToast("已连接 " + state.deviceName);
              enterTransferView();
            } catch (e) {
              if (e.status === 401) state.requiresPasscode = true;
              enterPairView(e.message || "配对失败，请重试");
              if (state.requiresPasscode) $("passcodeInput").focus();
            } finally {
              btn.disabled = false;
              btn.textContent = "立即连接";
            }
          }

          async function bootstrap() {
            loadIdentity();
            const query = new URLSearchParams(window.location.search);
            const qrCode = (query.get("code") || "").trim();
            if (qrCode) state.deviceId = (query.get("id") || "").trim();
            if (qrCode) {
              try { window.history.replaceState({}, document.title, window.location.pathname); } catch (_) {}
            }
            if (/MicroMessenger/i.test(navigator.userAgent || "")) {
              $("wechatTip").classList.remove("hidden");
            }
            try {
              const info = await apiJson("/api/info");
              verifyComputer(info);
              state.deviceId = info.deviceId;
              state.deviceName = info.deviceName || "Mac 电脑";
              state.requiresPasscode = info.requiresPasscode !== false;
              $("computerName").textContent = state.deviceName;
            } catch (e) {
              enterPairView(e.message || "请确认与电脑在同一 Wi-Fi 下");
              return;
            }

            if (qrCode) {
              try {
                await pairWithCode(qrCode);
                return;
              } catch (e) {
                enterPairView(e.message || "二维码已失效，请输入连接密码或重新扫码");
                return;
              }
            }

            const savedToken = storage.getItem(tokenKey(state.deviceId));
            if (savedToken) {
              try {
                const ping = await apiJson("/api/ping", {
                  headers: { "Authorization": "Bearer " + savedToken }
                });
                verifyComputer(ping);
                state.token = savedToken;
                state.deviceName = ping.deviceName || state.deviceName;
                state.saveDirName = ping.saveDirName || "下载";
                if (ping.canRename && ping.clientName) updateClientName(ping.clientName);
                enterTransferView();
                return;
              } catch (e) {
                if (e.status === 401) storage.removeItem(tokenKey(state.deviceId));
              }
            }

            if (!state.requiresPasscode) {
              await pairManually();
            } else {
              enterPairView();
            }
          }

          function enqueueFiles(fileList) {
            if (!state.token || !fileList || !fileList.length) return;
            for (const file of Array.from(fileList)) {
              state.idSeed += 1;
              state.tasks.unshift({
                id: "t_" + state.idSeed,
                uploadId: uploadID(),
                deviceId: state.deviceId,
                attempts: 0,
                cancelled: false,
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

          async function uploadSingleFile(task) {
            const session = state.session;
            verifyComputer(task);
            // 电脑可能已经保存文件，但在回执送达前断线。优先补查回执，兼容尚未提供此接口的旧版本。
            if (task.attempts++ > 0) {
              try {
                const receipt = await apiJson("/api/upload/receipt", {
                  headers: {
                    "Authorization": "Bearer " + state.token,
                    "X-Upload-ID": task.uploadId,
                    "X-File-Name": encodeURIComponent(task.name),
                    "X-File-Size": String(task.size)
                  }
                });
                if (receipt.received && receipt.bytes === task.size) return receipt.savedName || task.name;
              } catch (e) {
                if (e.status !== 404) {
                  if (state.session === session) {
                    if (e.status === 401) enterPairView("配对已失效，请重新连接");
                    else if (!e.status) setOffline(true);
                  }
                  throw e;
                }
              }
            }
            if (session !== state.session || task.cancelled) throw new Error("已取消");
            if (state.offline) throw new Error("连接中断，请重试");
            return new Promise((resolve, reject) => {
              const xhr = new XMLHttpRequest();
              state.activeRequest = xhr;
              let timer, timedOut = false;
              function resetTimeout() {
                clearTimeout(timer);
                timer = setTimeout(() => { timedOut = true; xhr.abort(); }, 60000);
              }
              xhr.onloadend = () => {
                clearTimeout(timer);
                if (state.activeRequest === xhr) state.activeRequest = null;
              };
              const startedAt = Date.now();
              let lastPaint = 0;

              xhr.open("POST", "/api/upload", true);
              xhr.setRequestHeader("Authorization", "Bearer " + state.token);
              xhr.setRequestHeader("Content-Type", "application/octet-stream");
              xhr.setRequestHeader("X-Upload-ID", task.uploadId);
              xhr.setRequestHeader("X-File-Name", encodeURIComponent(task.name));
              xhr.setRequestHeader("X-File-Size", String(task.size));
              xhr.setRequestHeader("X-Device-Name", encodeURIComponent(state.clientName));

              xhr.upload.onprogress = (ev) => {
                resetTimeout();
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
                if (session !== state.session) { reject(new Error("已断开连接")); return; }
                if (xhr.status === 200 && parsed.ok && (parsed.bytes == null || parsed.bytes === task.size)) {
                  resolve(parsed.savedName || task.name);
                } else if (xhr.status === 401) {
                  enterPairView("配对已失效，请重新连接");
                  reject(new Error("凭证已失效"));
                } else {
                  reject(new Error(parsed.error || ("上传失败 (" + xhr.status + ")")));
                }
              };

              xhr.onerror = () => {
                setOffline(true);
                renderOutbox();
                reject(new Error("连接中断，请重试"));
              };
              xhr.onabort = () => {
                if (timedOut && state.session === session) { setOffline(true); renderOutbox(); }
                reject(new Error(timedOut ? "传输超时，请重试" : "已取消"));
              };
              xhr.send(task.file);
              resetTimeout();
            });
          }

          async function processUploadQueue() {
            if (state.uploading) return;
            state.uploading = true;
            try {
              while (state.token && !state.offline) {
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
                  next.file = null;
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

          function hasUnsentWork() {
            return state.tasks.some(t => !t.cancelled && t.status !== "done") ||
              $("btnSendText").disabled || !!$("sharedTextInput").value.trim();
          }

          function warnBeforeLeaving(event) {
            if (!hasUnsentWork()) return;
            event.preventDefault();
            event.returnValue = true;
          }

          function updateLeaveWarning() {
            if (hasUnsentWork()) window.addEventListener("beforeunload", warnBeforeLeaving);
            else window.removeEventListener("beforeunload", warnBeforeLeaving);
          }

          function renderTasks() {
            updateLeaveWarning();
            const hasTasks = state.tasks.length > 0;
            const hasOutbox = state.outbox.length > 0;
            $("emptyState").classList.toggle("hidden", hasTasks || hasOutbox);
            $("queueHeader").classList.toggle("hidden", !hasTasks);
            const hasDone = state.tasks.some((t) => t.status === "done");
            $("btnClearDone").classList.toggle("hidden", !hasDone);
            const completed = state.tasks.filter((t) => t.status === "done").length;
            $("queueTitle").textContent = "已发送 " + completed + " / " + state.tasks.length;

            const list = $("taskList");
            const order = { uploading: 0, queued: 1, failed: 2, done: 3 };
            const sorted = state.tasks.slice().sort((a, b) => order[a.status] - order[b.status]);
            list.innerHTML = sorted.map((task) => {
              const pct = task.status === "done" ? 100 : (task.size > 0 ? Math.min(100, Math.round((task.sent / task.size) * 100)) : 0);
              let metaText = "";
              let metaClass = "file-meta";
              let rightHtml = '<button class="text-btn" data-cancel="' + task.id + '" type="button">取消</button>';
              if (task.status === "queued") {
                metaText = "等待发送 · " + formatBytes(task.size);
              } else if (task.status === "uploading") {
                metaText = "发送中 · " + formatBytes(task.sent) + " / " + formatBytes(task.size) + " · " + formatSpeed(task.speed);
                metaClass = "file-meta ok";
              } else if (task.status === "done") {
                metaText = (task.savedName !== task.name ? "已另存为 " + task.savedName : "已保存到电脑") + " · " + formatBytes(task.size);
                metaClass = "file-meta ok";
                rightHtml = '<span style="color:var(--accent);font-weight:700;font-size:15px;">✓</span>';
              } else {
                metaText = task.error || "发送失败";
                metaClass = "file-meta err";
                rightHtml = '<button class="text-btn" data-cancel="' + task.id + '" type="button">移除</button>' +
                  '<button class="btn btn-outline btn-sm" data-retry="' + task.id + '" type="button">重试</button>';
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
                      '<div class="file-name" tabindex="0">' + escapeHtml(task.name) + '</div>' +
                      '<div id="meta_' + task.id + '" class="' + metaClass + '">' + escapeHtml(metaText) + '</div>' +
                    '</div>' +
                    rightHtml +
                  '</div>' +
                  progressHtml +
                '</div>'
              );
            }).join("");
          }

          function readyForDownload(item) {
            return item.status !== "sending" && item.status !== "awaitingReceipt" && !state.opening.has(item.id);
          }

          function readyForReceipt(item) {
            return item.status === "awaitingReceipt" && !state.opening.has(item.id) && !state.confirming.has(item.id);
          }

          function renderOutbox() {
            const items = state.outbox;
            $("outboxSection").classList.toggle("hidden", !items.length);
            $("emptyState").classList.toggle("hidden", items.length > 0 || state.tasks.length > 0);
            $("outboxTitle").textContent = "来自电脑 (" + items.length + ")";
            $("btnDownloadAll").classList.toggle("hidden", items.filter(readyForDownload).length < 2);
            $("btnAckAll").classList.toggle("hidden", items.filter(readyForReceipt).length < 2);
            $("btnDownloadAll").disabled = $("btnAckAll").disabled = state.offline;
            $("outboxList").innerHTML = items.map((item) => {
              const id = escapeHtml(item.id);
              const sending = item.status === "sending";
              const opening = state.opening.has(item.id);
              const waiting = item.status === "awaitingReceipt" && !opening;
              const disabled = state.offline || state.confirming.has(item.id) ? " disabled" : "";
              const ratio = item.size > 0 ? Math.min(100, Math.round(100 * item.sentBytes / item.size)) : 0;
              const metaText = sending ? "下载中 · " + formatBytes(item.sentBytes) + " / " + formatBytes(item.size)
                : (opening ? "正在打开下载 · " : waiting ? "请检查是否已保存 · " : "") + formatBytes(item.size);
              let actions = "";
              if (waiting) {
                actions = '<div class="row-actions">' +
                  '<button class="text-btn" data-download="' + id + '" type="button"' + disabled + '>重新下载</button>' +
                  '<button class="btn btn-primary btn-sm" data-ack="' + id + '" type="button"' + disabled + '>' +
                  (state.confirming.has(item.id) ? "确认中…" : "已收到") + '</button></div>';
              } else if (sending || opening) {
                actions = '<div class="progress-track"><div class="progress-fill" style="width:' + ratio + '%;"></div></div>';
              }
              return (
                '<div class="item-row">' +
                  '<div class="row-top">' +
                    '<div class="file-badge" aria-hidden="true">' +
                      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' +
                        '<path d="M12 4v12m0 0-4-4m4 4 4-4"/><path d="M4 20h16"/>' +
                      '</svg>' +
                    '</div>' +
                    '<div class="row-main">' +
                      '<div class="file-name" tabindex="0">' + escapeHtml(item.fileName) + '</div>' +
                      '<div class="file-meta">' + escapeHtml(metaText) + '</div>' +
                    '</div>' +
                    (readyForDownload(item) ? '<button class="btn btn-primary btn-sm" data-download="' + id + '" type="button"' + disabled + '>下载保存</button>' : '') +
                  '</div>' +
                  actions +
                '</div>'
              );
            }).join("");
          }

          // 浏览器不能可靠通知网页文件是否保存成功。继续由系统流式下载，只在用户确认后签收。
          function downloadOutboxItem(itemId) {
            const item = state.outbox.find((x) => x.id === itemId);
            if (!state.token || state.offline || !item || item.status === "sending" ||
                state.opening.has(itemId) || state.confirming.has(itemId)) return;
            const timer = setTimeout(() => {
              if (state.opening.get(itemId) !== timer) return;
              state.opening.delete(itemId);
              renderOutbox();
            }, 3500);
            state.opening.set(itemId, timer);
            renderOutbox();
            const anchor = document.createElement("a");
            anchor.href = "/api/outbox/download?id=" + encodeURIComponent(item.id) + "&token=" + encodeURIComponent(state.token);
            anchor.download = item.fileName;
            document.body.appendChild(anchor);
            anchor.click();
            anchor.remove();
          }

          async function acknowledge(itemId) {
            const item = state.outbox.find((x) => x.id === itemId);
            if (!state.token || state.offline || !item || !readyForReceipt(item)) return;
            const session = state.session;
            state.confirming.add(itemId);
            renderOutbox();
            try {
              await apiJson("/api/outbox/ack", {
                method: "POST",
                headers: {
                  "Authorization": "Bearer " + state.token,
                  "Content-Type": "application/json"
                },
                body: JSON.stringify({ id: itemId })
              });
              if (state.session !== session) return;
              state.receiptVersion++;
              state.outbox = state.outbox.filter((x) => x.id !== itemId);
            } catch (e) {
              if (state.session !== session) return;
              if (e.status === 401) enterPairView("配对已失效，请重新连接");
              else showToast("确认失败，请重试");
            } finally {
              if (state.session === session) {
                state.confirming.delete(itemId);
                renderOutbox();
              }
            }
          }

          async function pollOutboxOnce() {
            const session = state.session;
            if (!state.token || state.polling === session) return;
            state.polling = session;
            const version = state.receiptVersion;
            try {
              if (state.offline) {
                const info = await apiJson("/api/info");
                if (session !== state.session) return;
                if (info.deviceId !== state.deviceId) {
                  enterPairView("电脑地址已变化，请重新扫描原电脑的二维码");
                  return;
                }
              }
              const res = await apiJson("/api/outbox", {
                headers: { "Authorization": "Bearer " + state.token }
              });
              if (session !== state.session || state.receiptVersion !== version) return;
              if (res.deviceId && res.deviceId !== state.deviceId) {
                enterPairView("电脑地址已变化，请重新扫描原电脑的二维码");
                return;
              }
              const items = Array.isArray(res.items) ? res.items : [];
              const previous = new Map(state.outbox.map((i) => [i.id, i]));
              let added = 0;
              let changed = state.offline || state.outbox.length !== items.length;
              for (const item of items) {
                const old = previous.get(item.id);
                if (!old) added++;
                if (!old || item.status !== old.status || item.sentBytes !== old.sentBytes) {
                  changed = true;
                  clearTimeout(state.opening.get(item.id));
                  state.opening.delete(item.id);
                }
              }
              setOffline(false);
              state.outbox = items;
              if (changed) renderOutbox();
              if (added) showToast("电脑发来 " + added + " 个文件");
              processUploadQueue();
            } catch (e) {
              if (session !== state.session) return;
              if (e.status === 401) {
                enterPairView("电脑端已移除此设备信任，请重新连接");
              } else if (!state.offline) {
                setOffline(true);
                renderOutbox();
              }
            } finally {
              if (state.polling === session) state.polling = null;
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
            if (btn.disabled || !state.token) return;
            const body = JSON.stringify({ text });
            if (new TextEncoder().encode(body).byteLength > 64 * 1024) {
              showToast("文字过长，请分段发送");
              return;
            }
            const session = state.session;
            btn.disabled = true;
            btn.textContent = "发送中…";
            updateLeaveWarning();
            try {
              await apiJson("/api/text", {
                method: "POST",
                headers: {
                  "Authorization": "Bearer " + state.token,
                  "Content-Type": "application/json"
                },
                body
              });
              if (state.session !== session) return;
              if ($("sharedTextInput").value === text) {
                $("sharedTextInput").value = "";
                closeDialog("textModal", "btnText");
              }
              showToast("已发送到电脑剪贴板");
            } catch (e) {
              if (state.session !== session) return;
              if (e.status === 401) enterPairView("配对已失效，请重新连接");
              else showToast(e.message || "发送失败");
            } finally {
              btn.disabled = false;
              btn.textContent = "发送并复制";
              updateLeaveWarning();
            }
          }

          function closeDialog(id, trigger) {
            if (!$(id).classList.contains("show")) return;
            if (id === "renameModal" && $("btnSaveRename").disabled) return;
            $(id).classList.remove("show");
            $(trigger).focus();
          }

          // 绑定所有交互事件。
          $("btnPair").addEventListener("click", pairManually);
          $("btnReconnect").addEventListener("click", pollOutboxOnce);
          window.addEventListener("online", pollOutboxOnce);
          window.addEventListener("offline", () => {
            if (state.token) {
              setOffline(true);
              renderOutbox();
            }
          });
          document.addEventListener("visibilitychange", () => {
            if (!document.hidden) pollOutboxOnce();
          });
          document.addEventListener("keydown", (e) => {
            if (e.isComposing || e.key !== "Escape") return;
            closeDialog("textModal", "btnText");
            closeDialog("renameModal", "btnRename");
          });
          $("sharedTextInput").addEventListener("input", updateLeaveWarning);
          $("sharedTextInput").addEventListener("keydown", (e) => {
            if (!e.isComposing && (e.ctrlKey || e.metaKey) && e.key === "Enter") {
              e.preventDefault();
              sendSharedText();
            }
          });
          $("renameInput").addEventListener("keydown", (e) => {
            if (!e.isComposing && e.key === "Enter") $("btnSaveRename").click();
          });
          $("passcodeInput").addEventListener("keydown", (e) => {
            if (!e.isComposing && e.key === "Enter") pairManually();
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
            const cancelId = e.target.closest("[data-cancel]")?.dataset.cancel;
            if (cancelId) {
              const current = state.tasks.find((t) => t.id === cancelId);
              if (current?.status === "uploading") {
                current.cancelled = true;
                state.activeRequest?.abort();
              }
              else state.tasks = state.tasks.filter((t) => t.id !== cancelId);
              renderTasks();
              return;
            }
            const retryId = e.target.closest("[data-retry]")?.getAttribute("data-retry");
            if (!retryId) return;
            const target = state.tasks.find((t) => t.id === retryId);
            if (!target || target.status !== "failed") return;
            target.cancelled = false;
            target.status = "queued";
            target.sent = 0;
            target.error = "";
            renderTasks();
            processUploadQueue();
          });
          $("outboxList").addEventListener("click", (e) => {
            const itemId = e.target.closest("[data-download]")?.getAttribute("data-download");
            if (itemId) downloadOutboxItem(itemId);
            const receiptId = e.target.closest("[data-ack]")?.dataset.ack;
            if (receiptId) acknowledge(receiptId);
          });
          $("btnDownloadAll").addEventListener("click", () => {
            state.outbox.filter(readyForDownload).forEach((item) => downloadOutboxItem(item.id));
          });
          $("btnAckAll").addEventListener("click", async () => {
            const session = state.session;
            const items = state.outbox.filter(readyForReceipt);
            if (!window.confirm("已保存这 " + items.length + " 个文件？确认后将从列表移除。")) return;
            for (const item of items) {
              if (state.session !== session || state.offline) break;
              await acknowledge(item.id);
            }
          });

          $("btnText").addEventListener("click", () => {
            $("textModal").classList.add("show");
            setTimeout(() => $("sharedTextInput").focus(), 60);
          });
          $("btnCancelText").addEventListener("click", () => closeDialog("textModal", "btnText"));
          $("btnSendText").addEventListener("click", sendSharedText);

          $("btnRename").addEventListener("click", () => {
            $("renameInput").value = state.clientName;
            $("renameModal").classList.add("show");
            setTimeout(() => $("renameInput").focus(), 60);
          });
          $("btnCancelRename").addEventListener("click", () => closeDialog("renameModal", "btnRename"));
          $("btnSaveRename").addEventListener("click", async () => {
            const button = $("btnSaveRename");
            if (button.disabled || !state.token) return;
            const next = $("renameInput").value.trim().slice(0, 40);
            if (!next) {
              showToast("请输入本机名称");
              $("renameInput").focus();
              return;
            }
            if (next === state.clientName) return closeDialog("renameModal", "btnRename");
            const session = state.session;
            button.disabled = $("btnCancelRename").disabled = $("btnDisconnect").disabled = $("renameInput").disabled = true;
            button.textContent = "保存中";
            let saved = false;
            try {
              const res = await apiJson("/api/device/name", {
                method: "POST",
                headers: { "Content-Type": "application/json", "Authorization": "Bearer " + state.token },
                body: JSON.stringify({ deviceId: state.deviceId, clientName: next })
              });
              if (state.session !== session) return;
              verifyComputer(res);
              if (!res.clientName) throw new Error("电脑未确认名称，请重试");
              updateClientName(res.clientName);
              saved = true;
              showToast("本机名称已更新");
            } catch (e) {
              if (state.session !== session) return;
              if (e.status === 401) enterPairView("配对已失效，请重新连接");
              else if (e.status === 404) showToast("请更新电脑端，或在重新配对时修改名称");
              else showToast(e.message || "未能保存名称，请重试");
            } finally {
              button.disabled = $("btnCancelRename").disabled = $("btnDisconnect").disabled = $("renameInput").disabled = false;
              button.textContent = "保存";
              if (saved) closeDialog("renameModal", "btnRename");
            }
          });
          function notifyDisconnect() {
            if (state.token) fetch("/api/disconnect", {
              method: "POST", keepalive: true, headers: { Authorization: "Bearer " + state.token }
            }).catch(() => {});
          }
          window.addEventListener("pagehide", notifyDisconnect);
          $("btnDisconnect").addEventListener("click", () => {
            if (hasUnsentWork() &&
                !window.confirm("断开后将清空未完成的发送和文字草稿，仍要断开吗？")) return;
            notifyDisconnect();
            state.tasks = [];
            $("sharedTextInput").value = "";
            enterPairView();
            renderTasks();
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
