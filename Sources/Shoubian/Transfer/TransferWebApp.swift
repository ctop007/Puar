import Foundation

/// 内嵌移动网页版快传资源（纯局域网零外部依赖，适配各类手机与桌面浏览器）。
enum TransferWebApp {
    /// 品牌松青纸片矢量图标，供浏览器标签页与主屏幕书签使用。
    static let iconSVG = #"""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">
      <defs>
        <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0%" stop-color="#119C73"/>
          <stop offset="100%" stop-color="#086E50"/>
        </linearGradient>
      </defs>
      <rect width="128" height="128" rx="30" fill="url(#g)"/>
      <path d="M36 42c0-5.5 4.5-10 10-10h36c5.5 0 10 4.5 10 10v28L66 96H46c-5.5 0-10-4.5-10-10V42z" fill="#FFFFFF"/>
      <path d="M66 96V74c0-2.2 1.8-4 4-4h22L66 96z" fill="#CBEADF"/>
    </svg>
    """#

    /// 完整单页移动网页版快传应用，采用松青手作精工设计语言并自动适配浅深双色。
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
      <meta name="theme-color" content="#F3F5F3" media="(prefers-color-scheme: light)">
      <meta name="theme-color" content="#101413" media="(prefers-color-scheme: dark)">
      <link rel="icon" type="image/svg+xml" href="/favicon.svg">
      <link rel="apple-touch-icon" href="/favicon.svg">
      <title>Puar 快传</title>
      <style>
        :root {
          --bg: #F3F5F3;
          --bg-glow: radial-gradient(110% 52% at 50% 0%, rgba(11, 135, 98, 0.085) 0%, rgba(11, 135, 98, 0) 68%);
          --surface: #FFFFFF;
          --surface-2: #F7F9F8;
          --surface-glass: rgba(243, 245, 243, 0.84);
          --surface-soft: #E6F5EE;
          --surface-soft-hover: #D8EEE4;
          --stroke: rgba(18, 32, 26, 0.085);
          --stroke-strong: rgba(18, 32, 26, 0.16);
          --accent: #0B8762;
          --accent-hover: #087253;
          --accent-ink: #076649;
          --accent-on: #FFFFFF;
          --accent-grad: linear-gradient(135deg, #10976F 0%, #097A58 100%);
          --text: #141B18;
          --text-sub: #5B6761;
          --text-muted: #88948E;
          --danger: #D03842;
          --danger-soft: #FDECEE;
          --warn: #B56C14;
          --warn-soft: #FDF3E4;
          --cat-image-bg: #E5F5EE;
          --cat-image-fg: #0A7B59;
          --cat-audio-bg: #EEEBFA;
          --cat-audio-fg: #5B45B8;
          --cat-video-bg: #FDF0E6;
          --cat-video-fg: #C0601C;
          --cat-doc-bg: #E9F1FD;
          --cat-doc-fg: #2B5EC4;
          --cat-archive-bg: #F5EFE6;
          --cat-archive-fg: #8B6334;
          --cat-other-bg: #EEF1EF;
          --cat-other-fg: #56635D;
          --shadow-sm: 0 2px 8px rgba(14, 28, 21, 0.04);
          --shadow-md: 0 10px 30px rgba(14, 28, 21, 0.065), 0 1px 2px rgba(14, 28, 21, 0.04);
          --shadow-btn: 0 6px 16px rgba(11, 135, 98, 0.24);
          --radius-xl: 22px;
          --radius-lg: 16px;
          --radius-md: 12px;
          --radius-sm: 9px;
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #101413;
            --bg-glow: radial-gradient(110% 48% at 50% 0%, rgba(34, 181, 136, 0.13) 0%, rgba(34, 181, 136, 0) 68%);
            --surface: #181E1C;
            --surface-2: #202724;
            --surface-glass: rgba(16, 20, 19, 0.84);
            --surface-soft: rgba(34, 181, 136, 0.14);
            --surface-soft-hover: rgba(34, 181, 136, 0.22);
            --stroke: rgba(235, 245, 240, 0.09);
            --stroke-strong: rgba(235, 245, 240, 0.17);
            --accent: #22B588;
            --accent-hover: #2BC495;
            --accent-ink: #6FE3BA;
            --accent-on: #072219;
            --accent-grad: linear-gradient(135deg, #2AC293 0%, #1CA379 100%);
            --text: #EFF4F2;
            --text-sub: #9AA7A1;
            --text-muted: #6C7872;
            --danger: #F47177;
            --danger-soft: rgba(244, 113, 119, 0.16);
            --warn: #F0B056;
            --warn-soft: rgba(240, 176, 86, 0.15);
            --cat-image-bg: rgba(34, 181, 136, 0.16);
            --cat-image-fg: #66E0B7;
            --cat-audio-bg: rgba(140, 122, 238, 0.18);
            --cat-audio-fg: #B7AAFA;
            --cat-video-bg: rgba(235, 145, 76, 0.18);
            --cat-video-fg: #F5B47F;
            --cat-doc-bg: rgba(102, 152, 245, 0.18);
            --cat-doc-fg: #99BEFC;
            --cat-archive-bg: rgba(206, 162, 108, 0.18);
            --cat-archive-fg: #E2BE92;
            --cat-other-bg: rgba(160, 174, 168, 0.14);
            --cat-other-fg: #B5C1BC;
            --shadow-sm: 0 2px 10px rgba(0, 0, 0, 0.22);
            --shadow-md: 0 12px 32px rgba(0, 0, 0, 0.34);
            --shadow-btn: 0 6px 18px rgba(34, 181, 136, 0.22);
          }
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        html, body {
          margin: 0;
          padding: 0;
          background-color: var(--bg);
          color: var(--text);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Helvetica Neue", sans-serif;
          -webkit-font-smoothing: antialiased;
          min-height: 100%;
          overscroll-behavior-y: none;
          overflow-x: clip;
        }
        body {
          display: flex;
          flex-direction: column;
          min-height: 100dvh;
          background-image: var(--bg-glow);
          background-repeat: no-repeat;
        }
        .app-shell {
          width: 100%;
          max-width: 660px;
          margin: 0 auto;
          flex: 1;
          display: flex;
          flex-direction: column;
          min-width: 0;
        }

        /* 顶部磨砂吸顶导航栏 */
        .topbar {
          position: sticky;
          top: 0;
          z-index: 25;
          background: var(--surface-glass);
          backdrop-filter: saturate(180%) blur(20px);
          -webkit-backdrop-filter: saturate(180%) blur(20px);
          border-bottom: 1px solid var(--stroke);
          padding: calc(11px + env(safe-area-inset-top)) 16px 11px;
          display: flex;
          align-items: center;
          gap: 10px;
          min-width: 0;
        }
        .brand-mark {
          width: 38px;
          height: 38px;
          border-radius: 12px;
          background: var(--accent-grad);
          color: #FFFFFF;
          display: grid;
          place-items: center;
          flex-shrink: 0;
          box-shadow: 0 4px 12px rgba(11, 135, 98, 0.22);
        }
        .topbar-info {
          flex: 1;
          min-width: 0;
        }
        .topbar-title-row {
          display: flex;
          align-items: center;
          gap: 7px;
          min-width: 0;
        }
        .topbar-title {
          font-size: 16.5px;
          font-weight: 700;
          letter-spacing: -0.015em;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          min-width: 0;
        }
        .status-pill {
          display: inline-flex;
          align-items: center;
          gap: 5px;
          font-size: 11px;
          font-weight: 600;
          color: var(--accent-ink);
          background: var(--surface-soft);
          padding: 2.5px 8px;
          border-radius: 999px;
          flex-shrink: 0;
          line-height: 1.3;
        }
        .status-pill::before {
          content: "";
          width: 6px;
          height: 6px;
          border-radius: 50%;
          background: var(--accent);
          box-shadow: 0 0 0 3px rgba(11, 135, 98, 0.2);
        }
        .status-pill.offline {
          color: var(--danger);
          background: var(--danger-soft);
        }
        .status-pill.offline::before {
          background: var(--danger);
          box-shadow: none;
        }
        .topbar-sub {
          font-size: 12px;
          color: var(--text-sub);
          margin-top: 2px;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .topbar-actions {
          display: flex;
          align-items: center;
          gap: 6px;
          flex-shrink: 0;
        }
        .icon-btn {
          min-height: 38px;
          min-width: 38px;
          padding: 0 11px;
          border-radius: 11px;
          border: 1px solid var(--stroke);
          background: var(--surface);
          color: var(--text);
          font-size: 12.5px;
          font-weight: 600;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          gap: 5px;
          cursor: pointer;
          flex-shrink: 0;
          box-shadow: var(--shadow-sm);
          transition: transform 0.12s ease, background 0.15s ease, border-color 0.15s ease;
        }
        .icon-btn.square { padding: 0; width: 38px; }
        .icon-btn:active { transform: scale(0.95); opacity: 0.82; }

        /* 主内容区域 */
        .main-content {
          flex: 1;
          padding: 14px 16px calc(98px + env(safe-area-inset-bottom));
          display: flex;
          flex-direction: column;
          gap: 14px;
          min-width: 0;
        }
        .banner {
          border-radius: 14px;
          padding: 11px 14px;
          font-size: 12.5px;
          line-height: 1.5;
          background: var(--surface-soft);
          color: var(--accent-ink);
          border: 1px solid color-mix(in srgb, var(--accent) 18%, transparent);
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 10px;
          min-width: 0;
        }
        .banner.error {
          background: var(--danger-soft);
          color: var(--danger);
          border-color: color-mix(in srgb, var(--danger) 24%, transparent);
        }
        .banner-body {
          display: flex;
          align-items: center;
          gap: 8px;
          min-width: 0;
          flex: 1;
          overflow-wrap: anywhere;
        }
        .banner-body svg { flex-shrink: 0; }

        /* 配对登录页 */
        .pair-wrap {
          margin: auto 0;
          padding: 12px 0 32px;
        }
        .pair-card {
          background: var(--surface);
          border: 1px solid var(--stroke);
          border-radius: var(--radius-xl);
          padding: 26px 20px 22px;
          box-shadow: var(--shadow-md);
        }
        .pair-visual {
          display: flex;
          align-items: center;
          justify-content: center;
          gap: 14px;
          margin: 0 auto 18px;
        }
        .pair-node {
          width: 52px;
          height: 52px;
          border-radius: 16px;
          background: var(--surface-2);
          border: 1px solid var(--stroke);
          color: var(--text);
          display: grid;
          place-items: center;
        }
        .pair-node.mac {
          background: var(--surface-soft);
          border-color: color-mix(in srgb, var(--accent) 24%, transparent);
          color: var(--accent-ink);
        }
        .pair-bridge {
          display: flex;
          align-items: center;
          gap: 5px;
        }
        .pair-bridge span {
          width: 5px;
          height: 5px;
          border-radius: 50%;
          background: var(--accent);
          opacity: 0.35;
          animation: bridgePulse 1.6s infinite ease-in-out;
        }
        .pair-bridge span:nth-child(2) { animation-delay: 0.25s; opacity: 0.65; }
        .pair-bridge span:nth-child(3) { animation-delay: 0.5s; opacity: 0.95; }
        @keyframes bridgePulse {
          0%, 100% { transform: scale(0.85); opacity: 0.3; }
          50% { transform: scale(1.25); opacity: 1; }
        }
        .pair-title {
          text-align: center;
          font-size: 20px;
          font-weight: 700;
          letter-spacing: -0.02em;
          margin: 0 0 6px;
          overflow-wrap: anywhere;
        }
        .pair-desc {
          text-align: center;
          font-size: 13.5px;
          color: var(--text-sub);
          margin: 0 0 22px;
          line-height: 1.55;
        }
        .field-group {
          margin-bottom: 14px;
        }
        .field-label {
          display: block;
          font-size: 12px;
          font-weight: 600;
          color: var(--text-sub);
          margin: 0 0 6px 2px;
        }
        .field-wrap {
          position: relative;
        }
        .field {
          width: 100%;
          height: 46px;
          border-radius: 13px;
          border: 1px solid var(--stroke-strong);
          background: var(--surface-2);
          color: var(--text);
          padding: 0 14px;
          font-size: 15.5px;
          outline: none;
          transition: border-color 0.15s ease, box-shadow 0.15s ease, background 0.15s ease;
        }
        .field:focus {
          border-color: var(--accent);
          background: var(--surface);
          box-shadow: 0 0 0 3.5px color-mix(in srgb, var(--accent) 16%, transparent);
        }
        .field.code {
          text-align: center;
          letter-spacing: 3px;
          font-size: 19px;
          font-weight: 700;
          font-variant-numeric: tabular-nums;
          padding-right: 44px;
          padding-left: 44px;
        }
        .field-toggle {
          position: absolute;
          right: 6px;
          top: 50%;
          transform: translateY(-50%);
          width: 34px;
          height: 34px;
          border: none;
          background: transparent;
          color: var(--text-sub);
          border-radius: 9px;
          display: grid;
          place-items: center;
          cursor: pointer;
        }
        textarea.field {
          height: 132px;
          padding: 12px 14px;
          resize: none;
          font-family: inherit;
          line-height: 1.55;
          font-size: 15px;
        }
        .pair-footnote {
          margin-top: 14px;
          text-align: center;
          font-size: 12px;
          color: var(--text-muted);
          display: flex;
          align-items: center;
          justify-content: center;
          gap: 5px;
        }

        /* 通用按钮系统 */
        .btn {
          height: 46px;
          border-radius: 13px;
          font-size: 14.5px;
          font-weight: 600;
          border: none;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          gap: 7px;
          cursor: pointer;
          transition: transform 0.12s ease, opacity 0.15s ease, background 0.15s ease, border-color 0.15s ease;
          width: 100%;
          white-space: nowrap;
        }
        .btn:active { transform: scale(0.975); opacity: 0.88; }
        .btn:disabled { opacity: 0.45; cursor: not-allowed; transform: none; }
        .btn-primary {
          background: var(--accent-grad);
          color: var(--accent-on);
          box-shadow: var(--shadow-btn);
        }
        .btn-soft {
          background: var(--surface-soft);
          color: var(--accent-ink);
        }
        .btn-outline {
          background: var(--surface);
          color: var(--text);
          border: 1px solid var(--stroke-strong);
          box-shadow: var(--shadow-sm);
        }
        .btn-danger-outline {
          background: var(--surface);
          color: var(--danger);
          border: 1px solid color-mix(in srgb, var(--danger) 28%, transparent);
        }
        .btn-sm {
          height: 34px;
          padding: 0 12px;
          font-size: 12.5px;
          font-weight: 600;
          width: auto;
          border-radius: 10px;
          box-shadow: none;
          flex-shrink: 0;
        }
        .text-btn {
          border: none;
          background: transparent;
          color: var(--accent-ink);
          font-size: 12.5px;
          font-weight: 600;
          padding: 6px 8px;
          min-height: 36px;
          border-radius: 9px;
          cursor: pointer;
          display: inline-flex;
          align-items: center;
          gap: 4px;
          flex-shrink: 0;
          white-space: nowrap;
        }
        .text-btn.muted { color: var(--text-sub); }
        .text-btn:active { background: var(--surface-soft); }
        .text-btn:disabled { opacity: 0.45; cursor: not-allowed; }
        .btn:focus-visible, .icon-btn:focus-visible, .text-btn:focus-visible,
        .chip:focus-visible, .sort-select:focus-visible, .media-trigger:focus-visible {
          outline: 2px solid var(--accent);
          outline-offset: 2px;
        }

        /* 传输主视图 */
        .transfer-stack {
          display: flex;
          flex-direction: column;
          gap: 16px;
          flex: 1;
          min-width: 0;
        }

        /* 来自电脑收件箱卡片 */
        .panel-card {
          background: var(--surface);
          border: 1px solid var(--stroke);
          border-radius: var(--radius-xl);
          box-shadow: var(--shadow-md);
          overflow: hidden;
          min-width: 0;
        }
        .outbox-header {
          padding: 15px 16px 13px;
          background: linear-gradient(180deg, color-mix(in srgb, var(--surface-soft) 72%, var(--surface)) 0%, var(--surface) 100%);
          border-bottom: 1px solid var(--stroke);
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 10px;
          flex-wrap: wrap;
        }
        .outbox-heading {
          display: flex;
          align-items: center;
          gap: 10px;
          min-width: 0;
          flex: 1;
        }
        .outbox-icon {
          width: 34px;
          height: 34px;
          border-radius: 11px;
          background: var(--surface-soft);
          color: var(--accent-ink);
          display: grid;
          place-items: center;
          flex-shrink: 0;
        }
        .outbox-title-group { min-width: 0; }
        .outbox-title {
          font-size: 15px;
          font-weight: 700;
          color: var(--text);
          line-height: 1.25;
        }
        .outbox-summary {
          font-size: 12px;
          color: var(--text-sub);
          margin-top: 2px;
          font-variant-numeric: tabular-nums;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .outbox-head-actions {
          display: flex;
          align-items: center;
          gap: 6px;
          flex-wrap: wrap;
          flex-shrink: 0;
        }

        /* 筛选与排序工具栏 */
        .outbox-toolbar {
          padding: 10px 14px;
          background: var(--surface-2);
          border-bottom: 1px solid var(--stroke);
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 8px;
          flex-wrap: wrap;
        }
        .filter-chips {
          display: flex;
          align-items: center;
          gap: 6px;
          overflow-x: auto;
          scrollbar-width: none;
          max-width: 100%;
          padding-bottom: 1px;
        }
        .filter-chips::-webkit-scrollbar { display: none; }
        .chip {
          border: 1px solid var(--stroke);
          background: var(--surface);
          color: var(--text-sub);
          font-size: 12px;
          font-weight: 600;
          height: 30px;
          padding: 0 10px;
          border-radius: 999px;
          display: inline-flex;
          align-items: center;
          gap: 4px;
          cursor: pointer;
          white-space: nowrap;
          flex-shrink: 0;
          transition: background 0.15s ease, color 0.15s ease, border-color 0.15s ease;
        }
        .chip.active {
          background: var(--accent);
          color: var(--accent-on);
          border-color: var(--accent);
        }
        .chip-count {
          font-size: 11px;
          opacity: 0.78;
          font-variant-numeric: tabular-nums;
        }
        .sort-wrap {
          display: inline-flex;
          align-items: center;
          gap: 5px;
          background: var(--surface);
          border: 1px solid var(--stroke);
          border-radius: 9px;
          padding: 0 8px;
          height: 30px;
          color: var(--text-sub);
          flex-shrink: 0;
          margin-left: auto;
        }
        .sort-select {
          border: none;
          background: transparent;
          color: var(--text);
          font-size: 12px;
          font-weight: 600;
          outline: none;
          cursor: pointer;
          padding-right: 2px;
          max-width: 128px;
        }

        /* 音频迷你试听条 */
        .audio-bar {
          margin: 10px 12px 2px;
          padding: 10px 12px;
          border-radius: 14px;
          background: var(--cat-audio-bg);
          color: var(--cat-audio-fg);
          display: flex;
          align-items: center;
          gap: 10px;
          min-width: 0;
        }
        .audio-play-btn {
          width: 34px;
          height: 34px;
          border-radius: 50%;
          border: none;
          background: var(--cat-audio-fg);
          color: #FFFFFF;
          display: grid;
          place-items: center;
          flex-shrink: 0;
          cursor: pointer;
        }
        .audio-meta {
          flex: 1;
          min-width: 0;
        }
        .audio-name {
          font-size: 12.5px;
          font-weight: 700;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .audio-progress-row {
          display: flex;
          align-items: center;
          gap: 8px;
          margin-top: 4px;
        }
        .audio-range {
          flex: 1;
          min-width: 0;
          accent-color: var(--cat-audio-fg);
          height: 4px;
          margin: 0;
        }
        .audio-time {
          font-size: 11px;
          font-variant-numeric: tabular-nums;
          opacity: 0.88;
          flex-shrink: 0;
        }
        .audio-close {
          width: 28px;
          height: 28px;
          border-radius: 50%;
          border: none;
          background: transparent;
          color: currentColor;
          display: grid;
          place-items: center;
          cursor: pointer;
          flex-shrink: 0;
        }

        /* 内嵌分组列表样式（对齐原生系统清透高级感，同时扩大窄屏文件名可见宽度） */
        .outbox-list, .task-list {
          padding: 0;
          display: flex;
          flex-direction: column;
          gap: 0;
        }
        .outbox-tip {
          padding: 9px 16px 12px;
          font-size: 11.5px;
          color: var(--text-muted);
          display: flex;
          align-items: center;
          gap: 6px;
          background: var(--surface-2);
          border-top: 1px solid var(--stroke);
        }
        .queue-header {
          padding: 13px 16px;
          border-bottom: 1px solid var(--stroke);
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 8px;
          flex-wrap: wrap;
        }
        .section-title {
          font-size: 14px;
          font-weight: 700;
          color: var(--text);
          display: inline-flex;
          align-items: center;
          gap: 7px;
        }
        .section-dot {
          width: 8px;
          height: 8px;
          border-radius: 50%;
          background: var(--accent);
        }
        .item-row {
          background: var(--surface);
          padding: 12px 15px;
          min-width: 0;
          position: relative;
          transition: background 0.15s ease;
        }
        .item-row + .item-row {
          border-top: 1px solid var(--stroke);
        }
        .item-row.is-playing {
          background: color-mix(in srgb, var(--cat-audio-bg) 52%, var(--surface));
        }
        .row-top {
          display: flex;
          align-items: center;
          gap: 12px;
          min-width: 0;
        }

        /* 左侧文件图标 / 图片缩略图 / 音频试听触发器 */
        .media-box {
          width: 44px;
          height: 44px;
          border-radius: 12px;
          display: grid;
          place-items: center;
          flex-shrink: 0;
          position: relative;
          overflow: hidden;
          border: none;
          padding: 0;
        }
        .media-box.cat-image { background: var(--cat-image-bg); color: var(--cat-image-fg); }
        .media-box.cat-audio { background: var(--cat-audio-bg); color: var(--cat-audio-fg); }
        .media-box.cat-video { background: var(--cat-video-bg); color: var(--cat-video-fg); }
        .media-box.cat-doc { background: var(--cat-doc-bg); color: var(--cat-doc-fg); }
        .media-box.cat-archive { background: var(--cat-archive-bg); color: var(--cat-archive-fg); }
        .media-box.cat-other { background: var(--cat-other-bg); color: var(--cat-other-fg); }
        .media-trigger {
          cursor: pointer;
          transition: transform 0.12s ease;
        }
        .media-trigger:active { transform: scale(0.94); }
        .thumb-img {
          width: 100%;
          height: 100%;
          object-fit: cover;
          display: block;
        }
        .audio-pill-badge {
          position: absolute;
          right: 3px;
          bottom: 3px;
          width: 17px;
          height: 17px;
          border-radius: 50%;
          background: var(--cat-audio-fg);
          color: #FFFFFF;
          display: grid;
          place-items: center;
          box-shadow: 0 1px 4px rgba(0, 0, 0, 0.22);
        }
        .row-main {
          flex: 1;
          min-width: 0;
          overflow: hidden;
        }
        .file-name {
          font-size: 14px;
          font-weight: 600;
          line-height: 1.35;
          color: var(--text);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          font-variant-numeric: tabular-nums;
          cursor: pointer;
        }
        .file-name:focus, .file-name.expanded {
          white-space: normal;
          overflow-wrap: anywhere;
        }
        .file-subline {
          display: flex;
          align-items: center;
          gap: 6px;
          margin-top: 3px;
          min-width: 0;
          flex-wrap: wrap;
        }
        .ext-tag {
          font-size: 10px;
          font-weight: 700;
          letter-spacing: 0.02em;
          padding: 1.5px 5.5px;
          border-radius: 5px;
          background: var(--surface);
          border: 1px solid var(--stroke);
          color: var(--text-sub);
          text-transform: uppercase;
          flex-shrink: 0;
        }
        .file-meta {
          font-size: 12px;
          color: var(--text-sub);
          font-variant-numeric: tabular-nums;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          min-width: 0;
        }
        .panel-card .file-meta { white-space: normal; overflow-wrap: anywhere; }
        .file-meta.ok { color: var(--accent-ink); font-weight: 500; }
        .file-meta.err { color: var(--danger); white-space: normal; overflow-wrap: anywhere; }
        .row-right {
          display: flex;
          align-items: center;
          gap: 4px;
          flex-shrink: 0;
        }
        .row-actions {
          display: flex;
          align-items: center;
          justify-content: flex-end;
          gap: 8px;
          margin-top: 8px;
          padding-top: 8px;
          border-top: 1px dashed var(--stroke);
          flex-wrap: wrap;
        }
        .done-check {
          width: 26px;
          height: 26px;
          border-radius: 50%;
          background: var(--surface-soft);
          color: var(--accent-ink);
          display: grid;
          place-items: center;
          flex-shrink: 0;
        }
        .progress-track {
          height: 5px;
          border-radius: 999px;
          background: color-mix(in srgb, var(--text) 10%, transparent);
          margin-top: 9px;
          overflow: hidden;
        }
        .progress-fill {
          height: 100%;
          border-radius: 999px;
          background: var(--accent-grad);
          width: 0%;
          transition: width 0.14s linear;
        }
        .progress-fill.indeterminate {
          width: 40% !important;
          animation: slideTrack 1.25s infinite ease-in-out;
        }
        @keyframes slideTrack {
          0% { transform: translateX(-110%); }
          100% { transform: translateX(280%); }
        }

        /* 精致空状态欢迎卡 */
        .empty-box {
          margin: auto 0;
          background: var(--surface);
          border: 1px solid var(--stroke);
          border-radius: var(--radius-xl);
          padding: 34px 22px 28px;
          text-align: center;
          box-shadow: var(--shadow-md);
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
        }
        .empty-art {
          width: 74px;
          height: 74px;
          border-radius: 24px;
          background: linear-gradient(145deg, var(--surface-soft) 0%, color-mix(in srgb, var(--accent) 16%, transparent) 100%);
          color: var(--accent-ink);
          display: grid;
          place-items: center;
          margin-bottom: 16px;
          box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.5);
        }
        .empty-title {
          font-size: 17px;
          font-weight: 700;
          letter-spacing: -0.015em;
          color: var(--text);
          margin-bottom: 6px;
        }
        .empty-sub {
          font-size: 13px;
          line-height: 1.6;
          color: var(--text-sub);
          max-width: 280px;
        }
        .empty-pills {
          margin-top: 18px;
          display: flex;
          flex-wrap: wrap;
          justify-content: center;
          gap: 7px;
        }
        .empty-pill {
          font-size: 11.5px;
          font-weight: 600;
          color: var(--text-sub);
          background: var(--surface-2);
          border: 1px solid var(--stroke);
          padding: 4px 10px;
          border-radius: 999px;
        }

        /* 底部悬浮磨砂操作坞 */
        .bottom-bar {
          position: fixed;
          left: 0;
          right: 0;
          bottom: 0;
          z-index: 30;
          background: var(--surface-glass);
          backdrop-filter: saturate(180%) blur(20px);
          -webkit-backdrop-filter: saturate(180%) blur(20px);
          border-top: 1px solid var(--stroke);
          padding: 10px 16px calc(12px + env(safe-area-inset-bottom));
        }
        .bottom-inner {
          max-width: 660px;
          margin: 0 auto;
          display: grid;
          grid-template-columns: 1.15fr 0.85fr;
          gap: 10px;
        }
        .bottom-inner .btn { height: 48px; border-radius: 14px; }

        /* 拖拽蒙层 */
        .drop-overlay {
          position: fixed;
          inset: 0;
          z-index: 45;
          background: color-mix(in srgb, var(--accent) 18%, rgba(10, 18, 15, 0.45));
          backdrop-filter: blur(8px);
          -webkit-backdrop-filter: blur(8px);
          display: none;
          align-items: center;
          justify-content: center;
          padding: 24px;
        }
        .drop-overlay.show { display: flex; }
        .drop-box {
          background: var(--surface);
          border: 2px dashed var(--accent);
          border-radius: 24px;
          padding: 36px 30px;
          text-align: center;
          font-size: 16px;
          font-weight: 700;
          color: var(--accent-ink);
          box-shadow: var(--shadow-md);
        }

        /* 抽屉式弹窗与图片灯箱 */
        .modal-mask {
          position: fixed;
          inset: 0;
          z-index: 50;
          background: rgba(10, 16, 13, 0.48);
          backdrop-filter: blur(4px);
          -webkit-backdrop-filter: blur(4px);
          display: flex;
          align-items: flex-end;
          justify-content: center;
          padding: 12px;
          opacity: 0;
          visibility: hidden;
          pointer-events: none;
          transition: opacity 0.2s ease, visibility 0.2s ease;
        }
        .modal-mask.show {
          opacity: 1;
          visibility: visible;
          pointer-events: auto;
        }
        .modal-card {
          width: 100%;
          max-width: 450px;
          background: var(--surface);
          border: 1px solid var(--stroke);
          border-radius: 24px;
          padding: 10px 18px 18px;
          max-height: calc(100dvh - 32px - env(safe-area-inset-bottom));
          margin-bottom: env(safe-area-inset-bottom);
          overflow-y: auto;
          box-shadow: 0 18px 44px rgba(0, 0, 0, 0.28);
          transform: translateY(22px);
          transition: transform 0.24s cubic-bezier(0.22, 1, 0.36, 1);
        }
        .modal-mask.show .modal-card { transform: translateY(0); }
        .sheet-handle {
          width: 38px;
          height: 4px;
          border-radius: 999px;
          background: var(--stroke-strong);
          margin: 0 auto 14px;
        }
        @media (min-width: 560px) {
          .modal-mask { align-items: center; }
          .sheet-handle { display: none; }
          .modal-card { padding-top: 20px; }
        }
        .modal-title {
          font-size: 16.5px;
          font-weight: 700;
          margin: 0 0 6px;
        }
        .modal-sub {
          font-size: 12.5px;
          color: var(--text-sub);
          margin: 0 0 14px;
          line-height: 1.5;
        }
        .modal-actions {
          display: flex;
          gap: 9px;
          margin-top: 12px;
        }
        .info-kv {
          background: var(--surface-2);
          border: 1px solid var(--stroke);
          border-radius: 13px;
          padding: 10px 12px;
          margin-bottom: 14px;
          font-size: 12.5px;
          color: var(--text-sub);
          display: flex;
          flex-direction: column;
          gap: 5px;
        }
        .info-kv-row {
          display: flex;
          justify-content: space-between;
          gap: 10px;
        }
        .info-kv-val {
          color: var(--text);
          font-weight: 600;
          text-align: right;
          overflow: hidden;
          text-overflow: ellipsis;
          white-space: nowrap;
        }

        /* 图片灯箱 */
        .lightbox-mask {
          position: fixed;
          inset: 0;
          z-index: 55;
          background: rgba(8, 12, 10, 0.92);
          backdrop-filter: blur(12px);
          -webkit-backdrop-filter: blur(12px);
          display: none;
          flex-direction: column;
          padding: calc(12px + env(safe-area-inset-top)) 16px calc(16px + env(safe-area-inset-bottom));
        }
        .lightbox-mask.show { display: flex; }
        .lightbox-top {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 10px;
          color: #FFFFFF;
          min-width: 0;
        }
        .lightbox-title {
          font-size: 14px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          min-width: 0;
        }
        .lightbox-close {
          width: 36px;
          height: 36px;
          border-radius: 50%;
          border: 1px solid rgba(255, 255, 255, 0.22);
          background: rgba(255, 255, 255, 0.12);
          color: #FFFFFF;
          display: grid;
          place-items: center;
          cursor: pointer;
          flex-shrink: 0;
        }
        .lightbox-stage {
          flex: 1;
          min-height: 0;
          display: grid;
          place-items: center;
          padding: 14px 0;
        }
        .lightbox-stage img {
          max-width: 100%;
          max-height: 100%;
          object-fit: contain;
          border-radius: 12px;
          box-shadow: 0 12px 36px rgba(0, 0, 0, 0.45);
        }
        .lightbox-foot {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 10px;
          flex-wrap: wrap;
        }
        .lightbox-hint {
          font-size: 12px;
          color: rgba(255, 255, 255, 0.72);
        }

        /* 轻提示气泡 */
        .toast {
          position: fixed;
          left: 50%;
          bottom: calc(86px + env(safe-area-inset-bottom));
          transform: translateX(-50%) translateY(14px);
          background: rgba(18, 25, 22, 0.92);
          color: #FFFFFF;
          padding: 10px 16px;
          border-radius: 999px;
          font-size: 13px;
          font-weight: 600;
          opacity: 0;
          pointer-events: none;
          transition: opacity 0.2s ease, transform 0.2s ease;
          z-index: 65;
          max-width: calc(100vw - 32px);
          overflow-wrap: anywhere;
          text-align: center;
          box-shadow: 0 8px 24px rgba(0, 0, 0, 0.22);
        }
        .toast.show {
          opacity: 1;
          transform: translateX(-50%) translateY(0);
        }
        .hidden { display: none !important; }

        /* 超窄屏精细适配（保障 320px 宽度零横向溢出） */
        @media (max-width: 380px) {
          .topbar { padding-left: 10px; padding-right: 10px; gap: 7px; }
          .brand-mark { display: none; }
          .icon-btn { min-height: 36px; min-width: 36px; padding: 0 8px; font-size: 12px; }
          .icon-btn.square { width: 36px; }
          .main-content { padding-left: 10px; padding-right: 10px; }
          .outbox-header { padding: 12px; }
          .outbox-toolbar { padding: 8px 10px; }
          .queue-header { padding: 11px 12px; }
          .item-row { padding: 10px 11px; }
          .row-top { gap: 9px; }
          .media-box { width: 38px; height: 38px; border-radius: 10px; }
          .btn-sm { padding: 0 9px; font-size: 12px; height: 32px; }
          .bottom-bar { padding-left: 10px; padding-right: 10px; }
          .bottom-inner { gap: 8px; grid-template-columns: 1fr 1fr; }
          .bottom-inner .btn { font-size: 13.5px; }
        }
        @media (prefers-reduced-motion: reduce) {
          *, *::before, *::after { animation: none !important; transition: none !important; }
        }
      </style>
    </head>
    <body>
      <div class="app-shell">
        <header class="topbar">
          <div class="brand-mark" aria-hidden="true">
            <svg width="20" height="20" viewBox="0 0 24 24" fill="none">
              <path d="M6 4.5C6 3.67 6.67 3 7.5 3h7.8c.83 0 1.5.67 1.5 1.5v9.8L12.3 19H7.5c-.83 0-1.5-.67-1.5-1.5v-13Z" fill="#FFFFFF"/>
              <path d="M12.3 19v-3.7c0-.55.45-1 1-1H17L12.3 19Z" fill="#BFE7D7"/>
            </svg>
          </div>
          <div class="topbar-info">
            <div class="topbar-title-row">
              <div id="computerName" class="topbar-title">Puar 快传</div>
              <span id="onlineBadge" class="status-pill hidden">已连接</span>
            </div>
            <div id="computerSub" class="topbar-sub">正在连接…</div>
          </div>
          <div class="topbar-actions">
            <button id="btnText" class="icon-btn hidden" type="button" title="发送文字到电脑剪贴板">
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round">
                <path d="M4 6h16M4 12h10M4 18h7"/><path d="m17 15 4 3-4 3"/>
              </svg>
              <span>发文字</span>
            </button>
            <button id="btnRename" class="icon-btn square hidden" type="button" title="本机设置与断开" aria-label="修改本机名称">
              <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                <path d="M12 20h9"/><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4Z"/>
              </svg>
            </button>
          </div>
        </header>

        <main class="main-content">
          <div id="wechatTip" class="banner hidden">
            <div class="banner-body">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                <circle cx="12" cy="12" r="10"/><path d="M12 16v-4M12 8h.01"/>
              </svg>
              <span>若微信内下载受限，请点右上角选择系统浏览器打开。</span>
            </div>
          </div>

          <div id="errorBanner" class="banner error hidden" role="alert"></div>

          <div id="connectionBanner" class="banner error hidden" role="status">
            <div class="banner-body">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                <path d="M1 1l22 22"/><path d="M16.72 11.06A10.94 10.94 0 0 1 19 12.55"/><path d="M5 12.55a10.94 10.94 0 0 1 5.17-2.39"/><path d="M10.71 5.05A16 16 0 0 1 22.58 9"/><path d="M1.42 9a15.91 15.91 0 0 1 4.7-2.88"/><path d="M8.53 16.11a6 6 0 0 1 6.95 0"/><line x1="12" y1="20" x2="12.01" y2="20"/>
              </svg>
              <span>电脑连接已中断，正在重连…</span>
            </div>
            <button id="btnReconnect" type="button" class="text-btn">重试</button>
          </div>

          <section id="pairView" class="pair-wrap hidden">
            <div class="pair-card">
              <div class="pair-visual" aria-hidden="true">
                <div class="pair-node">
                  <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">
                    <rect x="6" y="2" width="12" height="20" rx="2.5"/><path d="M11 18h2"/>
                  </svg>
                </div>
                <div class="pair-bridge"><span></span><span></span><span></span></div>
                <div class="pair-node mac">
                  <svg width="25" height="25" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">
                    <rect x="3" y="4" width="18" height="12" rx="2"/><path d="M2 20h20"/>
                  </svg>
                </div>
              </div>
              <h1 id="pairTitle" class="pair-title">连接 Mac 电脑</h1>
              <p id="pairDesc" class="pair-desc">正在检查局域网连接状态…</p>

              <div class="field-group">
                <label class="field-label" for="deviceNameInput">本机显示名称</label>
                <input id="deviceNameInput" class="field" type="text" maxlength="40" placeholder="例如：我的 iPhone">
              </div>

              <div id="passcodeGroup" class="field-group">
                <label class="field-label" for="passcodeInput">连接密码</label>
                <div class="field-wrap">
                  <input id="passcodeInput" class="field code hidden" type="password" aria-label="连接密码" maxlength="16" placeholder="输入电脑端连接密码" autocomplete="one-time-code">
                  <button id="btnTogglePass" class="field-toggle hidden" type="button" aria-label="显示或隐藏密码">
                    <svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                      <path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7-10-7-10-7Z"/><circle cx="12" cy="12" r="3"/>
                    </svg>
                  </button>
                </div>
              </div>

              <button id="btnPair" class="btn btn-primary" type="button">立即连接</button>
              <div class="pair-footnote">
                <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                  <path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10Z"/>
                </svg>
                <span>纯局域网直连 · 原文件不经任何云端服务器</span>
              </div>
            </div>
          </section>

          <section id="transferView" class="transfer-stack hidden">
            <div id="outboxSection" class="panel-card hidden">
              <div class="outbox-header">
                <div class="outbox-heading">
                  <div class="outbox-icon" aria-hidden="true">
                    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round">
                      <path d="M12 3v12m0 0-4-4m4 4 4-4"/><path d="M4 17v2a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-2"/>
                    </svg>
                  </div>
                  <div class="outbox-title-group">
                    <div id="outboxTitle" class="outbox-title">来自电脑</div>
                    <div id="outboxSummary" class="outbox-summary">准备就绪</div>
                  </div>
                </div>
                <div class="outbox-head-actions">
                  <button id="btnDownloadAll" class="btn btn-primary btn-sm" type="button">
                    <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
                      <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/>
                    </svg>
                    <span id="btnDownloadAllLabel">全部下载</span>
                  </button>
                  <button id="btnRedownloadAll" class="btn btn-outline btn-sm hidden" type="button">重新打包</button>
                  <button id="btnAckAll" class="btn btn-soft btn-sm hidden" type="button">全部已收到</button>
                </div>
              </div>

              <div id="outboxToolbar" class="outbox-toolbar hidden">
                <div id="filterChips" class="filter-chips" role="tablist" aria-label="按类型筛选"></div>
                <label class="sort-wrap" title="调整文件排序">
                  <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                    <path d="M3 6h13M3 12h9M3 18h5"/><path d="m16 14 3 3 3-3M19 7v10"/>
                  </svg>
                  <select id="outboxSort" class="sort-select" aria-label="文件排序方式">
                    <option value="default">发送顺序</option>
                    <option value="name-asc">名称 A→Z</option>
                    <option value="name-desc">名称 Z→A</option>
                    <option value="size-desc">体积大→小</option>
                    <option value="type">按类型分组</option>
                  </select>
                </label>
              </div>

              <div id="audioBar" class="audio-bar hidden">
                <button id="btnAudioToggle" class="audio-play-btn" type="button" aria-label="播放或暂停"></button>
                <div class="audio-meta">
                  <div id="audioTitle" class="audio-name">音频试听</div>
                  <div class="audio-progress-row">
                    <input id="audioSeek" class="audio-range" type="range" min="0" max="100" value="0" aria-label="播放进度">
                    <span id="audioTime" class="audio-time">00:00</span>
                  </div>
                </div>
                <button id="btnAudioClose" class="audio-close" type="button" aria-label="关闭试听">
                  <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round">
                    <path d="M18 6 6 18M6 6l12 12"/>
                  </svg>
                </button>
              </div>

              <div id="outboxList" class="outbox-list"></div>

              <div id="outboxZipTip" class="outbox-tip hidden">
                <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                  <path d="M21 8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16Z"/>
                </svg>
                <span>「全部下载」将无损打包为单个 ZIP，确保每个文件名与内容精准对应</span>
              </div>
            </div>

            <div id="queueSection" class="panel-card hidden">
              <div id="queueHeader" class="queue-header hidden">
                <span class="section-title"><span class="section-dot" aria-hidden="true"></span><span id="queueTitle">传输记录</span></span>
                <button id="btnClearDone" class="text-btn hidden" type="button">清空已完成</button>
              </div>
              <div id="taskList" class="task-list"></div>
            </div>

            <div id="emptyState" class="empty-box">
              <div class="empty-art" aria-hidden="true">
                <svg width="34" height="34" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">
                  <path d="M7 16V4m0 0-4 4m4-4 4 4"/><path d="M17 8v12m0 0 4-4m-4 4-4-4"/>
                </svg>
              </div>
              <div class="empty-title">随时在手机与 Mac 间双向快传</div>
              <div class="empty-sub">点击下方选择相册或文件即可直传电脑，电脑发来的图片、音频与文档也会实时出现在这里。</div>
              <div class="empty-pills">
                <span class="empty-pill">原画无损直传</span>
                <span class="empty-pill">局域网满速</span>
                <span class="empty-pill">多文件防错配打包</span>
              </div>
            </div>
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
            <span>选择文件</span>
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
          <div class="sheet-handle" aria-hidden="true"></div>
          <h2 class="modal-title">发送文字到电脑剪贴板</h2>
          <p class="modal-sub">发送后将直接写入 Mac 系统剪贴板，可在电脑上立刻粘贴。</p>
          <textarea id="sharedTextInput" class="field" placeholder="粘贴网址、验证码或任意文字片段…"></textarea>
          <div class="modal-actions">
            <button id="btnCancelText" class="btn btn-outline" type="button">取消</button>
            <button id="btnSendText" class="btn btn-primary" type="button">发送并复制</button>
          </div>
        </div>
      </div>

      <div id="renameModal" class="modal-mask" role="dialog" aria-modal="true" aria-label="本机设备设置">
        <div class="modal-card">
          <div class="sheet-handle" aria-hidden="true"></div>
          <h2 class="modal-title">本机显示名称</h2>
          <div class="info-kv">
            <div class="info-kv-row"><span>当前电脑</span><span id="modalComputerVal" class="info-kv-val">-</span></div>
            <div class="info-kv-row"><span>保存目录</span><span id="modalDirVal" class="info-kv-val">-</span></div>
          </div>
          <input id="renameInput" class="field" type="text" maxlength="40" placeholder="例如：我的 iPhone">
          <div class="modal-actions">
            <button id="btnDisconnect" class="btn btn-danger-outline" type="button">断开</button>
            <button id="btnCancelRename" class="btn btn-outline" type="button">取消</button>
            <button id="btnSaveRename" class="btn btn-primary" type="button">保存</button>
          </div>
        </div>
      </div>

      <div id="lightboxModal" class="lightbox-mask" role="dialog" aria-modal="true" aria-label="图片预览">
        <div class="lightbox-top">
          <div id="lightboxTitle" class="lightbox-title">图片预览</div>
          <button id="btnCloseLightbox" class="lightbox-close" type="button" aria-label="关闭预览">
            <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round">
              <path d="M18 6 6 18M6 6l12 12"/>
            </svg>
          </button>
        </div>
        <div class="lightbox-stage">
          <img id="lightboxImage" alt="图片预览">
        </div>
        <div class="lightbox-foot">
          <span class="lightbox-hint">提示：手机上可长按图片直接存储到相册</span>
          <button id="btnLightboxDownload" class="btn btn-primary btn-sm" type="button">下载原图</button>
        </div>
      </div>

      <div id="toast" class="toast" role="status"></div>

      <script>
        (() => {
          const $ = (id) => document.getElementById(id);
          const STORAGE_CLIENT_ID = "puar_web_client_id";
          const STORAGE_CLIENT_NAME = "puar_web_client_name";
          const STORAGE_TOKEN_PREFIX = "puar_web_token_";
          const STORAGE_SORT = "puar_web_outbox_sort";

          // 隐私模式下可能禁用本地存储，容错降级以保障本次扫码与传输流程不受阻。
          const storage = {
            getItem(key) { try { return localStorage.getItem(key); } catch (_) { return null; } },
            setItem(key, value) { try { localStorage.setItem(key, value); } catch (_) {} },
            removeItem(key) { try { localStorage.removeItem(key); } catch (_) {} }
          };

          // 自然数字中文排序器，确保 2 排在 10 之前且中英文混排符合直觉。
          const naturalCollator = typeof Intl !== "undefined" && Intl.Collator
            ? new Intl.Collator("zh-CN", { numeric: true, sensitivity: "base" })
            : null;
          function compareNames(a, b) {
            const sa = String(a || "");
            const sb = String(b || "");
            if (naturalCollator) return naturalCollator.compare(sa, sb);
            return sa.localeCompare(sb);
          }

          const CATEGORY_META = {
            all: { label: "全部", rank: 0 },
            image: { label: "图片", rank: 1 },
            audio: { label: "音频", rank: 2 },
            video: { label: "视频", rank: 3 },
            doc: { label: "文档", rank: 4 },
            archive: { label: "压缩包", rank: 5 },
            other: { label: "其他", rank: 6 }
          };

          const IMAGE_EXTS = new Set(["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff", "avif"]);
          const AUDIO_EXTS = new Set(["mp3", "m4a", "wav", "aac", "flac", "ogg", "oga", "opus", "amr", "caf"]);
          const VIDEO_EXTS = new Set(["mp4", "mov", "m4v", "mkv", "avi", "webm", "3gp"]);
          const DOC_EXTS = new Set(["pdf", "txt", "md", "log", "json", "csv", "xml", "html", "htm", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key"]);
          const ARCHIVE_EXTS = new Set(["zip", "rar", "7z", "tar", "gz", "dmg", "apk", "ipa"]);

          function fileExtension(name) {
            const text = String(name || "");
            const dot = text.lastIndexOf(".");
            if (dot <= 0 || dot === text.length - 1) return "";
            return text.slice(dot + 1).toLowerCase();
          }

          function fileCategory(name, mime) {
            const ext = fileExtension(name);
            if (IMAGE_EXTS.has(ext) || ext === "svg") return "image";
            if (AUDIO_EXTS.has(ext)) return "audio";
            if (VIDEO_EXTS.has(ext)) return "video";
            if (DOC_EXTS.has(ext)) return "doc";
            if (ARCHIVE_EXTS.has(ext)) return "archive";
            const m = String(mime || "").toLowerCase();
            if (m.startsWith("image/")) return "image";
            if (m.startsWith("audio/")) return "audio";
            if (m.startsWith("video/")) return "video";
            if (m.startsWith("text/") || m === "application/pdf") return "doc";
            return "other";
          }

          function isPreviewableImage(name) {
            return IMAGE_EXTS.has(fileExtension(name));
          }

          function isPreviewableAudio(name) {
            return AUDIO_EXTS.has(fileExtension(name));
          }

          function categoryIconSVG(cat, size = 19) {
            switch (cat) {
              case "image":
                return '<svg width="' + size + '" height="' + size + '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="18" height="18" rx="3"/><circle cx="8.5" cy="8.5" r="1.5"/><path d="m21 15-5-5L5 21"/></svg>';
              case "audio":
                return '<svg width="' + size + '" height="' + size + '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M9 18V5l12-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="18" cy="16" r="3"/></svg>';
              case "video":
                return '<svg width="' + size + '" height="' + size + '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="5" width="14" height="14" rx="2.5"/><path d="m22 7-6 4v2l6 4V7Z"/></svg>';
              case "doc":
                return '<svg width="' + size + '" height="' + size + '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8Z"/><path d="M14 2v6h6M8 13h8M8 17h5"/></svg>';
              case "archive":
                return '<svg width="' + size + '" height="' + size + '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16Z"/><path d="m3.3 7 8.7 5 8.7-5M12 22V12"/></svg>';
              default:
                return '<svg width="' + size + '" height="' + size + '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8Z"/><path d="M14 2v6h6"/></svg>';
            }
          }

          const PLAY_MINI_SVG = '<svg width="9" height="9" viewBox="0 0 24 24" fill="currentColor"><polygon points="6 4 20 12 6 20 6 4"/></svg>';
          const PAUSE_MINI_SVG = '<svg width="9" height="9" viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="4" width="4" height="16"/><rect x="14" y="4" width="4" height="16"/></svg>';
          const PLAY_LG_SVG = '<svg width="14" height="14" viewBox="0 0 24 24" fill="currentColor"><polygon points="6 4 20 12 6 20 6 4"/></svg>';
          const PAUSE_LG_SVG = '<svg width="14" height="14" viewBox="0 0 24 24" fill="currentColor"><rect x="6" y="4" width="4" height="16"/><rect x="14" y="4" width="4" height="16"/></svg>';

          const savedSort = storage.getItem(STORAGE_SORT);
          const validSorts = new Set(["default", "name-asc", "name-desc", "size-desc", "type"]);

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
            outboxFilter: "all",
            outboxSort: validSorts.has(savedSort) ? savedSort : "default",
            uploading: false,
            pollTimer: null,
            polling: null,
            receiptVersion: 0,
            session: 0,
            offline: false,
            activeRequest: null,
            opening: new Map(),
            confirming: new Set(),
            failedThumbs: new Set(),
            lightboxItemId: "",
            playingAudioId: "",
            audioPaused: true,
            idSeed: 0,
            batchSeed: 0,
            doneSeed: 0
          };

          // 单例音频播放器放在列表外部，避免列表状态刷新时打断试听。
          const audioPlayer = new Audio();
          audioPlayer.preload = "metadata";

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
            $("outboxSort").value = state.outboxSort;
          }

          function tokenKey(deviceId) {
            return STORAGE_TOKEN_PREFIX + (deviceId || "default");
          }

          function showToast(msg) {
            const el = $("toast");
            el.textContent = msg;
            el.classList.add("show");
            clearTimeout(showToast._t);
            showToast._t = setTimeout(() => el.classList.remove("show"), 2500);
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

          function formatDuration(sec) {
            if (!Number.isFinite(sec) || sec < 0) return "00:00";
            const s = Math.floor(sec);
            const m = Math.floor(s / 60);
            const r = s % 60;
            return String(m).padStart(2, "0") + ":" + String(r).padStart(2, "0");
          }

          function escapeHtml(str) {
            return String(str).replace(/[&<>"']/g, (m) => ({
              "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;"
            }[m]));
          }

          function stopAudioPreview() {
            audioPlayer.pause();
            audioPlayer.removeAttribute("src");
            audioPlayer.load();
            state.playingAudioId = "";
            state.audioPaused = true;
            $("audioBar").classList.add("hidden");
          }

          function closeLightbox() {
            state.lightboxItemId = "";
            $("lightboxModal").classList.remove("show");
            $("lightboxImage").removeAttribute("src");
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
            stopAudioPreview();
            closeLightbox();
            state.session += 1;
            if (state.token) storage.removeItem(tokenKey(state.deviceId));
            state.token = "";
            state.activeRequest?.abort();
            state.outbox = [];
            state.outboxFilter = "all";
            state.failedThumbs.clear();
            state.opening.forEach((timer) => clearTimeout(timer));
            state.opening.clear();
            state.confirming.clear();
            setOffline(false);
            $("textModal").classList.remove("show");
            $("renameModal").classList.remove("show");
            $("passcodeInput").value = "";
            $("passcodeInput").type = "password";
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
              ? "请输入电脑端「局域网快传」中显示的连接密码"
              : "这台电脑已开启免密直连，点击即可开始传文件";
            $("passcodeGroup").classList.toggle("hidden", !state.requiresPasscode);
            $("passcodeInput").classList.toggle("hidden", !state.requiresPasscode);
            $("btnTogglePass").classList.toggle("hidden", !state.requiresPasscode);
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
            renderOutbox();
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

          // 按自然序整批入队，避免多选文件时队列顺序倒置。
          function enqueueFiles(fileList) {
            if (!state.token || !fileList || !fileList.length) return;
            state.batchSeed += 1;
            const batchSeq = state.batchSeed;
            const files = Array.from(fileList);
            if (files.length > 1) {
              files.sort((a, b) => compareNames(a.name, b.name));
            }
            files.forEach((file, index) => {
              state.idSeed += 1;
              state.tasks.push({
                id: "t_" + state.idSeed,
                batchSeq,
                itemSeq: index,
                doneSeq: 0,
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
            });
            renderTasks();
            processUploadQueue();
          }

          async function uploadSingleFile(task) {
            const session = state.session;
            verifyComputer(task);
            // 若电脑已落盘但回执送达前断线，先补查回执再决定是否重传。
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

          // 与界面展示顺序严格一致，从排在最前的等待项依次发送。
          function nextQueuedTask() {
            const queued = state.tasks.filter((t) => t.status === "queued");
            if (!queued.length) return null;
            queued.sort((a, b) => (a.batchSeq - b.batchSeq) || (a.itemSeq - b.itemSeq));
            return queued[0];
          }

          async function processUploadQueue() {
            if (state.uploading) return;
            state.uploading = true;
            try {
              while (state.token && !state.offline) {
                const next = nextQueuedTask();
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
                  next.doneSeq = ++state.doneSeed;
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
            $("queueSection").classList.toggle("hidden", !hasTasks);
            $("queueHeader").classList.toggle("hidden", !hasTasks);
            const hasDone = state.tasks.some((t) => t.status === "done");
            $("btnClearDone").classList.toggle("hidden", !hasDone);
            const completed = state.tasks.filter((t) => t.status === "done").length;
            $("queueTitle").textContent = "发往电脑 · 已发送 " + completed + " / " + state.tasks.length;

            const list = $("taskList");
            const order = { uploading: 0, queued: 1, failed: 2, done: 3 };
            const sorted = state.tasks.slice().sort((a, b) => {
              const rankDiff = order[a.status] - order[b.status];
              if (rankDiff !== 0) return rankDiff;
              if (a.status === "done") return b.doneSeq - a.doneSeq;
              return (a.batchSeq - b.batchSeq) || (a.itemSeq - b.itemSeq);
            });
            list.innerHTML = sorted.map((task) => {
              const cat = fileCategory(task.name, task.file?.type);
              const ext = fileExtension(task.name);
              const pct = task.status === "done" ? 100 : (task.size > 0 ? Math.min(100, Math.round((task.sent / task.size) * 100)) : 0);
              let metaText = "";
              let metaClass = "file-meta";
              let rightHtml = '<button class="text-btn muted" data-cancel="' + task.id + '" type="button">取消</button>';
              if (task.status === "queued") {
                metaText = "等待发送 · " + formatBytes(task.size);
              } else if (task.status === "uploading") {
                metaText = "发送中 · " + formatBytes(task.sent) + " / " + formatBytes(task.size) + " · " + formatSpeed(task.speed);
                metaClass = "file-meta ok";
              } else if (task.status === "done") {
                metaText = (task.savedName !== task.name ? "已另存为 " + task.savedName : "已保存到电脑") + " · " + formatBytes(task.size);
                metaClass = "file-meta ok";
                rightHtml = '<span class="done-check" aria-label="已完成"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg></span>';
              } else {
                metaText = task.error || "发送失败";
                metaClass = "file-meta err";
                rightHtml = '<button class="text-btn muted" data-cancel="' + task.id + '" type="button">移除</button>' +
                  '<button class="btn btn-outline btn-sm" data-retry="' + task.id + '" type="button">重试</button>';
              }
              const progressHtml = (task.status === "uploading" || task.status === "queued")
                ? '<div class="progress-track"><div id="bar_' + task.id + '" class="progress-fill" style="width:' + pct + '%;"></div></div>'
                : "";
              const extHtml = ext ? '<span class="ext-tag">' + escapeHtml(ext.slice(0, 6)) + '</span>' : '';
              return (
                '<div class="item-row">' +
                  '<div class="row-top">' +
                    '<div class="media-box cat-' + cat + '" aria-hidden="true">' + categoryIconSVG(cat) + '</div>' +
                    '<div class="row-main">' +
                      '<div class="file-name" tabindex="0">' + escapeHtml(task.name) + '</div>' +
                      '<div class="file-subline">' + extHtml + '<div id="meta_' + task.id + '" class="' + metaClass + '">' + escapeHtml(metaText) + '</div></div>' +
                    '</div>' +
                    '<div class="row-right">' + rightHtml + '</div>' +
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

          function getSortedAndFilteredOutbox() {
            const indexed = state.outbox.map((item, idx) => ({
              item,
              idx,
              cat: fileCategory(item.fileName, item.mimeType)
            }));
            const filtered = state.outboxFilter === "all"
              ? indexed
              : indexed.filter((entry) => entry.cat === state.outboxFilter);

            const sortMode = state.outboxSort;
            filtered.sort((a, b) => {
              if (sortMode === "name-asc") {
                return compareNames(a.item.fileName, b.item.fileName) || (a.idx - b.idx);
              }
              if (sortMode === "name-desc") {
                return compareNames(b.item.fileName, a.item.fileName) || (a.idx - b.idx);
              }
              if (sortMode === "size-desc") {
                return (b.item.size - a.item.size) || compareNames(a.item.fileName, b.item.fileName);
              }
              if (sortMode === "type") {
                const rankDiff = (CATEGORY_META[a.cat]?.rank ?? 9) - (CATEGORY_META[b.cat]?.rank ?? 9);
                if (rankDiff !== 0) return rankDiff;
                return compareNames(a.item.fileName, b.item.fileName) || (a.idx - b.idx);
              }
              // 默认顺序保持电脑端最新批次在前、同批次按自然文件名整齐排列。
              return a.idx - b.idx;
            });
            return filtered.map((entry) => entry.item);
          }

          function buildDownloadURL(item) {
            return "/api/outbox/download/" + encodeURIComponent(item.id) + "/" +
              encodeURIComponent(item.fileName) + "?token=" + encodeURIComponent(state.token);
          }

          function buildThumbURL(item) {
            return "/api/outbox/thumb/" + encodeURIComponent(item.id) + "?token=" + encodeURIComponent(state.token);
          }

          function buildPreviewURL(item) {
            return "/api/outbox/preview/" + encodeURIComponent(item.id) + "?token=" + encodeURIComponent(state.token);
          }

          function buildArchiveURL(items) {
            const now = new Date();
            const stamp = String(now.getHours()).padStart(2, "0") + String(now.getMinutes()).padStart(2, "0");
            const filterTag = state.outboxFilter !== "all" && CATEGORY_META[state.outboxFilter]
              ? CATEGORY_META[state.outboxFilter].label + "_"
              : "";
            const archiveName = "Puar快传_" + filterTag + items.length + "个文件_" + stamp + ".zip";
            const allReady = state.outbox.filter(readyForDownload);
            const isFullDefaultSet = state.outboxFilter === "all" && items.length === allReady.length && items.length > 40;
            const query = isFullDefaultSet
              ? "?token=" + encodeURIComponent(state.token)
              : "?ids=" + encodeURIComponent(items.map((x) => x.id).join(",")) + "&token=" + encodeURIComponent(state.token);
            return {
              fileName: archiveName,
              url: "/api/outbox/archive/" + encodeURIComponent(archiveName) + query
            };
          }

          function renderFilterChips() {
            const counts = new Map();
            for (const item of state.outbox) {
              const cat = fileCategory(item.fileName, item.mimeType);
              counts.set(cat, (counts.get(cat) || 0) + 1);
            }
            if (state.outboxFilter !== "all" && !counts.has(state.outboxFilter)) {
              state.outboxFilter = "all";
            }
            const presentCats = Array.from(counts.keys()).sort((a, b) => (CATEGORY_META[a]?.rank ?? 9) - (CATEGORY_META[b]?.rank ?? 9));
            const chips = ['<button class="chip' + (state.outboxFilter === "all" ? ' active' : '') + '" data-filter="all" type="button" role="tab">全部 <span class="chip-count">' + state.outbox.length + '</span></button>'];
            if (presentCats.length > 1) {
              for (const cat of presentCats) {
                chips.push(
                  '<button class="chip' + (state.outboxFilter === cat ? ' active' : '') + '" data-filter="' + cat + '" type="button" role="tab">' +
                  escapeHtml(CATEGORY_META[cat].label) + ' <span class="chip-count">' + counts.get(cat) + '</span></button>'
                );
              }
            }
            $("filterChips").innerHTML = chips.join("");
          }

          function renderOutbox() {
            const allItems = state.outbox;
            $("outboxSection").classList.toggle("hidden", !allItems.length);
            $("emptyState").classList.toggle("hidden", allItems.length > 0 || state.tasks.length > 0);
            if (!allItems.length) {
              stopAudioPreview();
              $("outboxList").innerHTML = "";
              return;
            }

            if (state.playingAudioId && !allItems.some((x) => x.id === state.playingAudioId)) {
              stopAudioPreview();
            }

            renderFilterChips();
            const visibleItems = getSortedAndFilteredOutbox();
            const totalBytes = visibleItems.reduce((sum, item) => sum + (item.size || 0), 0);
            const downloadCandidates = visibleItems.filter(readyForDownload);
            const receiptCandidates = visibleItems.filter(readyForReceipt);

            $("outboxTitle").textContent = "来自电脑 (" + allItems.length + ")";
            $("outboxSummary").textContent = (state.outboxFilter === "all" ? "" : (CATEGORY_META[state.outboxFilter]?.label || "") + " · ") +
              visibleItems.length + " 个文件 · 共 " + formatBytes(totalBytes);
            $("outboxToolbar").classList.toggle("hidden", allItems.length < 2);
            $("outboxZipTip").classList.toggle("hidden", downloadCandidates.length < 2);

            const dlAllBtn = $("btnDownloadAll");
            const redlAllBtn = $("btnRedownloadAll");
            const ackAllBtn = $("btnAckAll");
            dlAllBtn.classList.toggle("hidden", downloadCandidates.length < 2);
            redlAllBtn.classList.toggle("hidden", downloadCandidates.length >= 2 || receiptCandidates.length < 2);
            ackAllBtn.classList.toggle("hidden", receiptCandidates.length < 2);
            dlAllBtn.disabled = redlAllBtn.disabled = ackAllBtn.disabled = state.offline;
            $("btnDownloadAllLabel").textContent = state.outboxFilter === "all"
              ? "全部下载"
              : "下载" + (CATEGORY_META[state.outboxFilter]?.label || "当前") + " (" + downloadCandidates.length + ")";

            $("outboxList").innerHTML = visibleItems.map((item) => {
              const id = escapeHtml(item.id);
              const cat = fileCategory(item.fileName, item.mimeType);
              const ext = fileExtension(item.fileName);
              const sending = item.status === "sending";
              const opening = state.opening.has(item.id);
              const waiting = item.status === "awaitingReceipt" && !opening;
              const disabled = state.offline || state.confirming.has(item.id) ? " disabled" : "";
              const ratio = item.size > 0 ? Math.min(100, Math.round(100 * item.sentBytes / item.size)) : 0;
              const isPlayingHere = state.playingAudioId === item.id && !state.audioPaused;

              let metaText = formatBytes(item.size);
              let metaClass = "file-meta";
              if (sending) {
                metaText = "传输中 · " + formatBytes(item.sentBytes) + " / " + formatBytes(item.size);
                metaClass = "file-meta ok";
              } else if (opening) {
                metaText = "正在拉起系统下载 · " + formatBytes(item.size);
                metaClass = "file-meta ok";
              } else if (waiting) {
                metaText = "已发送，请确认是否已保存 · " + formatBytes(item.size);
                metaClass = "file-meta ok";
              }

              let mediaHtml = '<div class="media-box cat-' + cat + '" aria-hidden="true">' + categoryIconSVG(cat) + '</div>';
              if (isPreviewableImage(item.fileName) && !state.offline && !state.failedThumbs.has(item.id)) {
                mediaHtml =
                  '<button class="media-box cat-image media-trigger" type="button" data-preview-image="' + id + '" title="点击查看大图" aria-label="预览图片 ' + escapeHtml(item.fileName) + '">' +
                    '<img class="thumb-img" loading="lazy" decoding="async" data-thumb-id="' + id + '" src="' + escapeHtml(buildThumbURL(item)) + '" alt="">' +
                  '</button>';
              } else if (isPreviewableImage(item.fileName)) {
                mediaHtml =
                  '<button class="media-box cat-image media-trigger" type="button" data-preview-image="' + id + '" title="点击查看大图" aria-label="预览图片 ' + escapeHtml(item.fileName) + '">' +
                    categoryIconSVG("image") +
                  '</button>';
              } else if (isPreviewableAudio(item.fileName)) {
                mediaHtml =
                  '<button class="media-box cat-audio media-trigger" type="button" data-play-audio="' + id + '" title="点击试听音频" aria-label="试听音频 ' + escapeHtml(item.fileName) + '">' +
                    categoryIconSVG("audio") +
                    '<span class="audio-pill-badge" aria-hidden="true">' + (isPlayingHere ? PAUSE_MINI_SVG : PLAY_MINI_SVG) + '</span>' +
                  '</button>';
              }

              let actions = "";
              if (waiting) {
                actions = '<div class="row-actions">' +
                  '<button class="text-btn muted" data-download="' + id + '" type="button"' + disabled + '>重新下载</button>' +
                  '<button class="btn btn-primary btn-sm" data-ack="' + id + '" type="button"' + disabled + '>' +
                  (state.confirming.has(item.id) ? "确认中…" : "已收到") + '</button></div>';
              } else if (sending || opening) {
                const fillClass = opening && !sending ? "progress-fill indeterminate" : "progress-fill";
                actions = '<div class="progress-track"><div data-outbox-bar="' + id + '" class="' + fillClass + '" style="width:' + ratio + '%;"></div></div>';
              }

              const extHtml = ext ? '<span class="ext-tag">' + escapeHtml(ext.slice(0, 6)) + '</span>' : '';
              return (
                '<div class="item-row' + (state.playingAudioId === item.id ? ' is-playing' : '') + '" data-outbox-row="' + id + '">' +
                  '<div class="row-top">' +
                    mediaHtml +
                    '<div class="row-main">' +
                      '<div class="file-name" tabindex="0">' + escapeHtml(item.fileName) + '</div>' +
                      '<div class="file-subline">' + extHtml + '<div data-outbox-meta="' + id + '" class="' + metaClass + '">' + escapeHtml(metaText) + '</div></div>' +
                    '</div>' +
                    (readyForDownload(item) ? '<div class="row-right"><button class="btn btn-primary btn-sm" data-download="' + id + '" type="button"' + disabled + '>下载保存</button></div>' : '') +
                  '</div>' +
                  actions +
                '</div>'
              );
            }).join("");
          }

          // 仅进度字节变化时局部更新，避免重建列表导致图片缩略图闪烁。
          function patchOutboxProgress(items) {
            for (const item of items) {
              if (item.status !== "sending") continue;
              const ratio = item.size > 0 ? Math.min(100, Math.round(100 * item.sentBytes / item.size)) : 0;
              const bar = document.querySelector('[data-outbox-bar="' + CSS.escape(item.id) + '"]');
              if (bar) {
                bar.classList.remove("indeterminate");
                bar.style.width = ratio + "%";
              }
              const meta = document.querySelector('[data-outbox-meta="' + CSS.escape(item.id) + '"]');
              if (meta) {
                meta.textContent = "传输中 · " + formatBytes(item.sentBytes) + " / " + formatBytes(item.size);
              }
            }
          }

          // 仅音频播放状态切换时局部更新高亮与图标，避免列表重绘闪烁。
          function syncAudioRowState() {
            const rows = $("outboxList").querySelectorAll("[data-outbox-row]");
            rows.forEach((row) => {
              const id = row.dataset.outboxRow;
              const active = id === state.playingAudioId;
              row.classList.toggle("is-playing", active);
              const badge = row.querySelector(".audio-pill-badge");
              if (badge) {
                badge.innerHTML = (active && !state.audioPaused) ? PAUSE_MINI_SVG : PLAY_MINI_SVG;
              }
            });
          }

          function triggerAnchorDownload(url, fileName) {
            const anchor = document.createElement("a");
            anchor.href = url;
            anchor.download = fileName;
            document.body.appendChild(anchor);
            anchor.click();
            anchor.remove();
          }

          // 单文件下载采用含编码文件名的独立路径，由系统流式落盘并在用户确认后签收。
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
            triggerAnchorDownload(buildDownloadURL(item), item.fileName);
          }

          // 多个文件全部下载时走服务端流式无压缩打包，单次触发下载以彻底杜绝文件名与内容错配。
          function downloadOutboxArchive(items) {
            if (!state.token || state.offline || !items.length) return;
            if (items.length === 1) {
              downloadOutboxItem(items[0].id);
              return;
            }
            const available = items.filter((item) => item.status !== "sending" && !state.opening.has(item.id) && !state.confirming.has(item.id));
            if (!available.length) return;
            for (const item of available) {
              const timer = setTimeout(() => {
                if (state.opening.get(item.id) !== timer) return;
                state.opening.delete(item.id);
                renderOutbox();
              }, 8000);
              state.opening.set(item.id, timer);
            }
            renderOutbox();
            const archive = buildArchiveURL(available);
            showToast("正在打包 " + available.length + " 个文件（ZIP）…");
            triggerAnchorDownload(archive.url, archive.fileName);
          }

          function openImagePreview(itemId) {
            const item = state.outbox.find((x) => x.id === itemId);
            if (!item || state.offline || !state.token) return;
            state.lightboxItemId = item.id;
            $("lightboxTitle").textContent = item.fileName + " · " + formatBytes(item.size);
            $("lightboxImage").src = buildPreviewURL(item);
            $("lightboxModal").classList.add("show");
          }

          function toggleAudioPreview(itemId) {
            const item = state.outbox.find((x) => x.id === itemId);
            if (!item || state.offline || !state.token) return;
            if (state.playingAudioId === item.id) {
              if (audioPlayer.paused) {
                audioPlayer.play().catch(() => showToast("音频播放失败，请尝试下载后播放"));
              } else {
                audioPlayer.pause();
              }
              return;
            }
            state.playingAudioId = item.id;
            state.audioPaused = false;
            $("audioTitle").textContent = item.fileName;
            $("audioTime").textContent = "加载中…";
            $("audioSeek").value = "0";
            $("btnAudioToggle").innerHTML = PAUSE_LG_SVG;
            $("audioBar").classList.remove("hidden");
            audioPlayer.src = buildPreviewURL(item);
            audioPlayer.play().catch(() => {
              state.audioPaused = true;
              $("btnAudioToggle").innerHTML = PLAY_LG_SVG;
              syncAudioRowState();
              showToast("无法在线试听此音频，请点击下载保存");
            });
            syncAudioRowState();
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
              if (state.lightboxItemId === itemId) closeLightbox();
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
              let structuralChanged = state.offline || state.outbox.length !== items.length;
              let progressOnlyChanged = false;
              for (let idx = 0; idx < items.length; idx++) {
                const item = items[idx];
                const old = previous.get(item.id);
                if (!old) added++;
                if (!old || state.outbox[idx]?.id !== item.id || item.status !== old.status || item.fileName !== old.fileName) {
                  structuralChanged = true;
                  clearTimeout(state.opening.get(item.id));
                  state.opening.delete(item.id);
                } else if (item.sentBytes !== old.sentBytes) {
                  progressOnlyChanged = true;
                  clearTimeout(state.opening.get(item.id));
                  state.opening.delete(item.id);
                }
              }
              setOffline(false);
              state.outbox = items;
              if (structuralChanged) renderOutbox();
              else if (progressOnlyChanged) patchOutboxProgress(items);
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

          // 音频试听器事件同步。
          audioPlayer.addEventListener("play", () => {
            state.audioPaused = false;
            $("btnAudioToggle").innerHTML = PAUSE_LG_SVG;
            syncAudioRowState();
          });
          audioPlayer.addEventListener("pause", () => {
            state.audioPaused = true;
            $("btnAudioToggle").innerHTML = PLAY_LG_SVG;
            if (state.playingAudioId) syncAudioRowState();
          });
          audioPlayer.addEventListener("timeupdate", () => {
            const dur = audioPlayer.duration;
            const cur = audioPlayer.currentTime;
            if (Number.isFinite(dur) && dur > 0) {
              $("audioSeek").value = String(Math.round((cur / dur) * 100));
              $("audioTime").textContent = formatDuration(cur) + " / " + formatDuration(dur);
            } else {
              $("audioTime").textContent = formatDuration(cur);
            }
          });
          audioPlayer.addEventListener("ended", () => {
            state.audioPaused = true;
            $("btnAudioToggle").innerHTML = PLAY_LG_SVG;
            $("audioSeek").value = "0";
            syncAudioRowState();
          });
          audioPlayer.addEventListener("error", () => {
            if (!state.playingAudioId) return;
            stopAudioPreview();
            showToast("音频暂不支持在线播放，请点击下载保存");
            syncAudioRowState();
          });

          $("btnAudioToggle").addEventListener("click", () => {
            if (!state.playingAudioId) return;
            if (audioPlayer.paused) audioPlayer.play().catch(() => {});
            else audioPlayer.pause();
          });
          $("audioSeek").addEventListener("input", (e) => {
            if (Number.isFinite(audioPlayer.duration) && audioPlayer.duration > 0) {
              audioPlayer.currentTime = (Number(e.target.value) / 100) * audioPlayer.duration;
            }
          });
          $("btnAudioClose").addEventListener("click", () => {
            stopAudioPreview();
            syncAudioRowState();
          });

          // 缩略图加载失败时优雅降级为分类矢量图标。
          $("outboxList").addEventListener("error", (e) => {
            const img = e.target;
            if (img && img.tagName === "IMG" && img.dataset.thumbId) {
              state.failedThumbs.add(img.dataset.thumbId);
              const parent = img.parentElement;
              if (parent) parent.innerHTML = categoryIconSVG("image");
            }
          }, true);

          // 绑定所有主交互事件。
          $("btnPair").addEventListener("click", pairManually);
          $("btnTogglePass").addEventListener("click", () => {
            const input = $("passcodeInput");
            input.type = input.type === "password" ? "text" : "password";
            input.focus();
          });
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
            if ($("lightboxModal").classList.contains("show")) {
              closeLightbox();
              return;
            }
            closeDialog("textModal", "btnText");
            closeDialog("renameModal", "btnRename");
          });
          $("textModal").addEventListener("click", (e) => {
            if (e.target === $("textModal")) closeDialog("textModal", "btnText");
          });
          $("renameModal").addEventListener("click", (e) => {
            if (e.target === $("renameModal")) closeDialog("renameModal", "btnRename");
          });
          $("btnCloseLightbox").addEventListener("click", closeLightbox);
          $("lightboxModal").addEventListener("click", (e) => {
            if (e.target === $("lightboxModal")) closeLightbox();
          });
          $("btnLightboxDownload").addEventListener("click", () => {
            if (state.lightboxItemId) downloadOutboxItem(state.lightboxItemId);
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
              } else {
                state.tasks = state.tasks.filter((t) => t.id !== cancelId);
              }
              renderTasks();
              return;
            }
            const retryId = e.target.closest("[data-retry]")?.getAttribute("data-retry");
            if (retryId) {
              const target = state.tasks.find((t) => t.id === retryId);
              if (!target || target.status !== "failed") return;
              target.cancelled = false;
              target.status = "queued";
              target.sent = 0;
              target.error = "";
              renderTasks();
              processUploadQueue();
              return;
            }
            const nameEl = e.target.closest(".file-name");
            if (nameEl) nameEl.classList.toggle("expanded");
          });

          $("filterChips").addEventListener("click", (e) => {
            const chip = e.target.closest("[data-filter]");
            if (!chip) return;
            const next = chip.dataset.filter;
            if (next && next !== state.outboxFilter) {
              state.outboxFilter = next;
              renderOutbox();
            }
          });
          $("outboxSort").addEventListener("change", (e) => {
            const next = e.target.value;
            if (validSorts.has(next)) {
              state.outboxSort = next;
              storage.setItem(STORAGE_SORT, next);
              renderOutbox();
            }
          });

          $("outboxList").addEventListener("click", (e) => {
            const previewImageId = e.target.closest("[data-preview-image]")?.dataset.previewImage;
            if (previewImageId) {
              openImagePreview(previewImageId);
              return;
            }
            const playAudioId = e.target.closest("[data-play-audio]")?.dataset.playAudio;
            if (playAudioId) {
              toggleAudioPreview(playAudioId);
              return;
            }
            const itemId = e.target.closest("[data-download]")?.getAttribute("data-download");
            if (itemId) {
              downloadOutboxItem(itemId);
              return;
            }
            const receiptId = e.target.closest("[data-ack]")?.dataset.ack;
            if (receiptId) {
              acknowledge(receiptId);
              return;
            }
            const nameEl = e.target.closest(".file-name");
            if (nameEl) nameEl.classList.toggle("expanded");
          });
          $("btnDownloadAll").addEventListener("click", () => {
            const items = getSortedAndFilteredOutbox().filter(readyForDownload);
            downloadOutboxArchive(items);
          });
          $("btnRedownloadAll").addEventListener("click", () => {
            const items = getSortedAndFilteredOutbox().filter(readyForReceipt);
            downloadOutboxArchive(items);
          });
          $("btnAckAll").addEventListener("click", async () => {
            const session = state.session;
            const items = getSortedAndFilteredOutbox().filter(readyForReceipt);
            if (!items.length) return;
            if (!window.confirm("已保存这 " + items.length + " 个文件？确认后将从列表移除。")) return;
            for (const item of items) {
              if (state.session !== session || state.offline) break;
              await acknowledge(item.id);
            }
          });

          $("btnText").addEventListener("click", () => {
            $("textModal").classList.add("show");
            setTimeout(() => $("sharedTextInput").focus(), 80);
          });
          $("btnCancelText").addEventListener("click", () => closeDialog("textModal", "btnText"));
          $("btnSendText").addEventListener("click", sendSharedText);

          $("btnRename").addEventListener("click", () => {
            $("modalComputerVal").textContent = state.deviceName;
            $("modalDirVal").textContent = state.saveDirName;
            $("renameInput").value = state.clientName;
            $("renameModal").classList.add("show");
            setTimeout(() => $("renameInput").focus(), 80);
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
