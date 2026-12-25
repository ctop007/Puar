import WebKit
import XCTest
@testable import Shoubian

final class TransferWebTests: XCTestCase {
    /// 在独立网页环境内模拟下载、断网与撤销，不访问真实设备、文件或浏览器存储。
    @MainActor
    func testWebTransferWaitsForReceiptAndRecoversConnectionOnSmallScreen() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let stub = WKUserScript(source: #"""
        window.item = {id: "one", fileName: "很长的文件名".repeat(40) + "&<测试>.pdf", size: 8192, status: "waiting", sentBytes: 0};
        window.downloads = 0;
        window.receipts = 0;
        window.messages = [];
        window.names = [];
        window.mode = "online";
        window.targetID = "test";
        window.pairID = "test";
        window.pairs = 0;
        window.uploads = [];
        window.queries = [];
        window.XMLHttpRequest = class {
          constructor() { this.upload = {}; this.headers = {}; }
          open() {}
          setRequestHeader(k, v) { this.headers[k] = v; }
          send(file) {
            uploads.push(this.headers["X-Upload-ID"]);
            setTimeout(() => { this.onerror(); this.onloadend(); }, 0);
          }
          abort() { this.onabort(); this.onloadend(); }
        };
        window.setInterval = (callback) => { window.poll = callback; return 1; };
        HTMLAnchorElement.prototype.click = () => { window.downloads++; };
        window.fetch = async (path, options) => {
            const response = (json, status = 200) => ({ok: status === 200, status, json: async () => json});
            if (path === "/api/info") return response({ok: true, deviceId: targetID, deviceName: "Mac".repeat(100), requiresPasscode: false});
            if (path === "/api/pair") { pairs++; return response({ok: true, token: "test", deviceId: pairID}); }
            if (path === "/api/upload/receipt") {
                queries.push(options.headers["X-Upload-ID"]);
                return response({ok: true, received: true, bytes: 5, savedName: "sample.txt"});
            }
            if (mode === "offline") throw new Error("offline");
            if (mode === "revoked") return response({ok: false}, 401);
            if (path === "/api/device/name") {
                if (options.headers.Authorization !== "Bearer test" || JSON.parse(options.body).deviceId !== "test") throw new Error();
                if (mode === "old") return response({ok: false}, 404);
                const name = JSON.parse(options.body).clientName;
                window.names.push(name);
                return response({ok: true, deviceId: targetID, clientName: name});
            }
            if (path === "/api/outbox") return response({ok: true, items: receipts ? [] : [{...item}]});
            if (path === "/api/text") {
                window.messages.push(JSON.parse(options.body).text);
                if (messages.length === 1) return response({ok: false, error: "无法复制"}, 500);
                return response({ok: true});
            }
            if (path === "/api/outbox/ack") {
                if (options.headers.Authorization !== "Bearer test" || JSON.parse(options.body).id !== "one") throw new Error();
                window.receipts++;
                return response({ok: true});
            }
            throw new Error("unexpected request");
        };
        """#, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        configuration.userContentController.addUserScript(stub)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 320, height: 568), configuration: configuration)
        defer { web.stopLoading() }
        web.loadHTMLString(TransferWebApp.indexHTML, baseURL: nil)
        for _ in 0..<120 {
            if try await web.evaluateJavaScript("!!document.querySelector('[data-download]')") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let result = try await web.callAsyncJavaScript(#"""
        const button = selector => document.querySelector(selector);
        const $ = id => document.getElementById(id);
        const checks = [];
        const check = (flag, step) => { if (!flag) checks.push(step); };
        const canLeave = () => window.dispatchEvent(new Event("beforeunload", { cancelable: true }));
        const wait = () => new Promise(resolve => setTimeout(resolve, 25));
        check(canLeave(), "空白页面不应拦截退出");
        check(document.documentElement.scrollWidth <= 320, "文件名溢出");
        const original = $("computerSub").textContent;
        $("btnRename").click();
        $("renameInput").value = "工作室的手机";
        for (const mode of ["offline", "old"]) {
            window.mode = mode;
            $("btnSaveRename").click();
            await wait();
            check($("computerSub").textContent === original && $("renameModal").classList.contains("show") &&
                  $("renameInput").value === "工作室的手机" && !$("btnSaveRename").disabled, "改名失败保留输入 " + mode);
        }
        window.mode = "online";
        $("btnSaveRename").click();
        $("btnSaveRename").click();
        await wait();
        check(names.length === 1 && names[0] === "工作室的手机" && $("computerSub").textContent.endsWith(names[0]) &&
              !$("renameModal").classList.contains("show"), "电脑确认后才更新名称");
        const download = button("[data-download]");
        download.click();
        download.click();
        check(downloads === 1, "重复下载");
        window.item.status = "sending";
        window.item.sentBytes = 4096;
        await window.poll();
        check(!button("[data-ack]") && !button("[data-download]"), "下载中按钮状态");
        check($("outboxList").textContent.includes("4.0 KB"), "下载进度");
        window.item.status = "awaitingReceipt";
        window.item.sentBytes = 8192;
        await window.poll();
        check(!!button("[data-ack]") && !!button("[data-download]"), "重新下载");
        check(document.documentElement.scrollWidth <= 320, "操作按钮溢出");
        await new Promise(resolve => setTimeout(resolve, 1050));
        check(receipts === 0, "网页擅自签收");
        window.mode = "offline";
        await window.poll();
        check(!$("connectionBanner").classList.contains("hidden") && button("[data-ack]").disabled, "离线处理");
        window.mode = "online";
        await window.poll();
        check($("connectionBanner").classList.contains("hidden") && !button("[data-ack]").disabled, "恢复连接");
        button("[data-ack]").click();
        await new Promise(resolve => setTimeout(resolve, 20));
        check(receipts === 1 && $("outboxSection").classList.contains("hidden"), "手动签收");
        $("btnText").click();
        const input = $("sharedTextInput");
        input.value = "测".repeat(22000);
        $("btnSendText").click();
        check(!messages.length && $("toast").textContent.includes("分段"), "超长文字应在本地提示");
        const draft = "  第一行\n第二行  ";
        input.value = draft;
        input.dispatchEvent(new Event("input"));
        check(!canLeave(), "未发送的文字需要提醒");
        window.confirm = () => false;
        $("btnDisconnect").click();
        check(input.value === draft && $("pairView").classList.contains("hidden"), "取消断开后保留草稿");
        $("btnSendText").click();
        $("btnSendText").click();
        await new Promise(resolve => setTimeout(resolve, 20));
        check(messages.length === 1 && input.value === draft && messages[0] === draft, "失败保留草稿且禁止连点");
        $("btnSendText").click();
        await new Promise(resolve => setTimeout(resolve, 20));
        check(messages.length === 2 && !input.value && !$("textModal").classList.contains("show"), "文字发送成功");
        check(canLeave(), "发送文字成功后可以退出");
        const addFiles = (...files) => {
            const picker = $("inputFiles");
            Object.defineProperty(picker, "files", { value: files, configurable: true });
            picker.dispatchEvent(new Event("change"));
        };
        const file = new File(["hello"], "sample.txt");
        addFiles(file);
        await wait();
        check(uploads.length === 1 && /^[0-9a-f-]{36}$/.test(uploads[0]), "稳定上传编号");
        check(!canLeave(), "未完成的上传需要提醒");
        await window.poll();
        button("[data-retry]").click();
        await wait();
        check(queries[0] === uploads[0] && uploads.length === 1 && $("taskList").textContent.includes("已保存到电脑"), "补查丢失的回执");
        check(canLeave(), "已保存的任务不阻止退出");
        addFiles(file, file);
        await wait();
        check(uploads.length === 2 && uploads[1] !== uploads[0], "再次选择同名文件并暂停后续任务");
        $("btnText").click();
        window.mode = "revoked";
        await window.poll();
        check(!$("pairView").classList.contains("hidden") && !$("textModal").classList.contains("show"), "撤销设备信任");
        window.mode = "online";
        const previous = pairs;
        window.targetID = "other";
        $("btnPair").click();
        await wait();
        check(pairs === previous && uploads.length === 2 && $("errorBanner").textContent.includes("地址已变化"), "旧地址已指向另一台电脑");
        window.targetID = "test";
        window.pairID = "other";
        $("btnPair").click();
        await wait();
        check(pairs === previous + 1 && uploads.length === 2 && !$("pairView").classList.contains("hidden"), "配对回复的设备不一致");
        window.pairID = "test";
        $("btnPair").click();
        await wait();
        check(uploads.length === 3 && $("pairView").classList.contains("hidden"), "重新连上原电脑后再恢复队列");
        return checks;
        """#, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [String], [])
    }

    /// 验证多文件打包全部下载仅触发单次归档请求、单文件下载路径含编码文件名、自然排序与分类筛选精确，以及手机上传正序排队且窄屏零溢出。
    @MainActor
    func testWebMultiFileArchiveDownloadSortingFilteringAndUploadOrder() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let stub = WKUserScript(source: #"""
        window.clickedLinks = [];
        window.uploadedNames = [];
        window.outboxFixture = [
          { id: "id-p10", fileName: "照片10.jpg", size: 5000, status: "waiting", sentBytes: 0, mimeType: "image/jpeg" },
          { id: "id-a2", fileName: "音频2.mp3", size: 2000, status: "waiting", sentBytes: 0, mimeType: "audio/mpeg" },
          { id: "id-p2", fileName: "照片2.jpg", size: 9000, status: "waiting", sentBytes: 0, mimeType: "image/jpeg" },
          { id: "id-a10", fileName: "音频10.mp3", size: 12000, status: "waiting", sentBytes: 0, mimeType: "audio/mpeg" },
          { id: "id-doc", fileName: "说明文档.pdf", size: 1000, status: "waiting", sentBytes: 0, mimeType: "application/pdf" },
          { id: "id-p1", fileName: "照片1.jpg", size: 3000, status: "waiting", sentBytes: 0, mimeType: "image/jpeg" },
          { id: "id-a1", fileName: "音频1.mp3", size: 4000, status: "waiting", sentBytes: 0, mimeType: "audio/mpeg" }
        ];
        window.setInterval = (cb) => { window.poll = cb; return 1; };
        HTMLAnchorElement.prototype.click = function() {
          window.clickedLinks.push({ href: this.getAttribute("href"), download: this.getAttribute("download") });
        };
        window.XMLHttpRequest = class {
          constructor() { this.upload = {}; this.headers = {}; this.status = 200; this.responseText = ""; }
          open() {}
          setRequestHeader(k, v) { this.headers[k] = v; }
          send(file) {
            const name = decodeURIComponent(this.headers["X-File-Name"] || "");
            window.uploadedNames.push(name);
            setTimeout(() => {
              this.responseText = JSON.stringify({ ok: true, received: true, savedName: name, bytes: file.size });
              this.onload();
              this.onloadend();
            }, 5);
          }
          abort() { this.onabort(); this.onloadend(); }
        };
        window.fetch = async (path) => {
          const response = (json, status = 200) => ({ ok: status === 200, status, json: async () => json });
          if (path === "/api/info") return response({ ok: true, deviceId: "mac-1", deviceName: "测试 Mac", requiresPasscode: false });
          if (path === "/api/pair") return response({ ok: true, token: "tok-1", deviceId: "mac-1", deviceName: "测试 Mac" });
          if (path === "/api/outbox") return response({ ok: true, deviceId: "mac-1", items: window.outboxFixture.map(x => ({ ...x })) });
          throw new Error("unexpected " + path);
        };
        """#, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        configuration.userContentController.addUserScript(stub)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 320, height: 568), configuration: configuration)
        defer { web.stopLoading() }
        web.loadHTMLString(TransferWebApp.indexHTML, baseURL: nil)
        for _ in 0..<120 {
            if try await web.evaluateJavaScript("document.querySelectorAll('#outboxList .file-name').length === 7") as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let result = try await web.callAsyncJavaScript(#"""
        const $ = id => document.getElementById(id);
        const checks = [];
        const check = (flag, msg) => { if (!flag) checks.push(msg); };
        const names = () => Array.from(document.querySelectorAll("#outboxList .file-name")).map(el => el.textContent);
        const wait = (ms = 40) => new Promise(r => setTimeout(r, ms));

        check(document.documentElement.scrollWidth <= 320, "多文件工具栏与列表在320px下不应横向溢出");
        check(!$("outboxToolbar").classList.contains("hidden"), "多文件时应展示筛选排序栏");
        check(!$("btnDownloadAll").classList.contains("hidden"), "多文件时应展示全部下载按钮");

        // 1. 按名称自然升序排序，验证 2 排在 10 之前。
        $("outboxSort").value = "name-asc";
        $("outboxSort").dispatchEvent(new Event("change"));
        const asc = names();
        check(asc.indexOf("照片1.jpg") < asc.indexOf("照片2.jpg") && asc.indexOf("照片2.jpg") < asc.indexOf("照片10.jpg"), "图片自然升序错误: " + asc.join(","));
        check(asc.indexOf("音频1.mp3") < asc.indexOf("音频2.mp3") && asc.indexOf("音频2.mp3") < asc.indexOf("音频10.mp3"), "音频自然升序错误: " + asc.join(","));

        // 2. 按体积降序排序。
        $("outboxSort").value = "size-desc";
        $("outboxSort").dispatchEvent(new Event("change"));
        const bySize = names();
        check(bySize[0] === "音频10.mp3" && bySize[bySize.length - 1] === "说明文档.pdf", "体积降序错误: " + bySize.join(","));

        // 3. 按类型分组排序（图片 -> 音频 -> 文档，且组内自然序）。
        $("outboxSort").value = "type";
        $("outboxSort").dispatchEvent(new Event("change"));
        const byType = names();
        check(
          JSON.stringify(byType) === JSON.stringify(["照片1.jpg", "照片2.jpg", "照片10.jpg", "音频1.mp3", "音频2.mp3", "音频10.mp3", "说明文档.pdf"]),
          "按类型分组排序错误: " + byType.join(",")
        );

        // 4. 点击「全部下载」仅触发单次流式打包下载，且 ids 按当前列表顺序精准对应。
        $("btnDownloadAll").click();
        check(window.clickedLinks.length === 1, "全部下载应仅触发1次打包请求，实际: " + window.clickedLinks.length);
        const archiveReq = window.clickedLinks[0];
        check(archiveReq.href.startsWith("/api/outbox/archive/"), "全部下载应请求归档接口: " + archiveReq.href);
        check(archiveReq.href.includes(encodeURIComponent("id-p1,id-p2,id-p10,id-a1,id-a2,id-a10,id-doc")), "归档 ids 顺序应与当前列表一致: " + archiveReq.href);
        check(archiveReq.download.endsWith(".zip"), "归档下载名应以 .zip 结尾: " + archiveReq.download);

        // 5. 模拟状态恢复后筛选「图片」，并验证单文件下载 URL 路径包含编码文件名。
        window.outboxFixture.forEach(x => { x.status = "awaitingReceipt"; });
        await window.poll();
        window.outboxFixture.forEach(x => { x.status = "waiting"; });
        await window.poll();
        document.querySelector('[data-filter="image"]').click();
        const imageOnly = names();
        check(JSON.stringify(imageOnly) === JSON.stringify(["照片1.jpg", "照片2.jpg", "照片10.jpg"]), "图片筛选结果错误: " + imageOnly.join(","));
        window.clickedLinks = [];
        document.querySelector('[data-download="id-p2"]').click();
        check(window.clickedLinks.length === 1, "单文件下载应触发1次请求");
        check(
          window.clickedLinks[0].href.startsWith("/api/outbox/download/id-p2/" + encodeURIComponent("照片2.jpg") + "?token="),
          "单文件下载路径应携带真实编码文件名: " + window.clickedLinks[0].href
        );

        // 6. 验证手机端批量选择多文件上传时，执行顺序按自然序正序上传（不再倒置）。
        const picker = $("inputFiles");
        const f10 = new File(["10"], "图10.png");
        const f2 = new File(["2"], "图2.png");
        const f1 = new File(["1"], "图1.png");
        Object.defineProperty(picker, "files", { value: [f10, f2, f1], configurable: true });
        picker.dispatchEvent(new Event("change"));
        await wait(120);
        check(
          JSON.stringify(window.uploadedNames) === JSON.stringify(["图1.png", "图2.png", "图10.png"]),
          "上传顺序应按自然正序执行，实际: " + window.uploadedNames.join(",")
        );
        return checks;
        """#, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [String], [])
    }
}
