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
}
