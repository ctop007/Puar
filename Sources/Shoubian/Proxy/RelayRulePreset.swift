import Foundation

/* 下列四份域名清单同步自 v2fly/domain-list-community，按原清单保留完整域名与后缀的匹配方式。
MIT License

Copyright (c) 2018-2019 V2Ray

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

*/
struct RelayRulePreset: Identifiable {
    let id: String
    let title: String
    let defaultAction: RelayRuleAction
    let entries: [String]

    var source: URL? {
        guard id != "lan", id != "cn-common" else { return nil }
        return URL(string: "https://github.com/v2fly/domain-list-community/blob/master/data/" + id)
    }

    func wire(action: RelayRuleAction) -> [String] {
        entries.map { $0 + "," + action.wire + ($0.hasPrefix("IP-CIDR") ? ",no-resolve" : "") }
    }

    static let all = [
        RelayRulePreset(id: "lan", title: "局域网", defaultAction: .direct, entries: [
            "DOMAIN,localhost", "DOMAIN-SUFFIX,local", "IP-CIDR,127.0.0.0/8", "IP-CIDR,10.0.0.0/8",
            "IP-CIDR,172.16.0.0/12", "IP-CIDR,192.168.0.0/16", "IP-CIDR,169.254.0.0/16",
            "IP-CIDR6,::1/128", "IP-CIDR6,fc00::/7", "IP-CIDR6,fe80::/10"
        ]),
        RelayRulePreset(id: "cn-common", title: "国内通用", defaultAction: .direct, entries: RelayChinaCommonRules.entries),
        RelayRulePreset(id: "apple-update", title: "Apple 系统更新", defaultAction: .direct, entries: [
            "DOMAIN-SUFFIX,appldnld.apple.com",
            "DOMAIN-SUFFIX,configuration.apple.com",
            "DOMAIN-SUFFIX,fcs-keys-pub-prod.cdn-apple.com",
            "DOMAIN-SUFFIX,gdmf-ados.apple.com",
            "DOMAIN-SUFFIX,gdmf.apple.com",
            "DOMAIN-SUFFIX,gg.apple.com",
            "DOMAIN-SUFFIX,gs.apple.com",
            "DOMAIN-SUFFIX,gsra.apple.com",
            "DOMAIN-SUFFIX,ig.apple.com",
            "DOMAIN-SUFFIX,mesu.apple.com",
            "DOMAIN-SUFFIX,oscdn.apple.com",
            "DOMAIN-SUFFIX,osrecovery.apple.com",
            "DOMAIN-SUFFIX,skl.apple.com",
            "DOMAIN-SUFFIX,swcdn.apple.com",
            "DOMAIN-SUFFIX,swdist.apple.com",
            "DOMAIN-SUFFIX,swdownload.apple.com",
            "DOMAIN-SUFFIX,swscan.apple.com",
            "DOMAIN-SUFFIX,updates-http.cdn-apple.com",
            "DOMAIN-SUFFIX,updates.cdn-apple.com",
            "DOMAIN-SUFFIX,wkms-public.apple.com",
            "DOMAIN-SUFFIX,xp.apple.com"
        ]),
        RelayRulePreset(id: "github-copilot", title: "GitHub Copilot", defaultAction: .proxy, entries: [
            "DOMAIN-SUFFIX,githubcopilot.com",
            "DOMAIN,copilot-proxy.githubusercontent.com",
            "DOMAIN,copilot-workspace.githubnext.com",
            "DOMAIN,production-copilot-host-westus.webpubsub.azure.com",
            "DOMAIN,copilotprodattachments.blob.core.windows.net",
            "DOMAIN,copilot-telemetry-service.githubusercontent.com",
            "DOMAIN,copilot-telemetry.githubusercontent.com"
        ]),
        RelayRulePreset(id: "npmjs", title: "npm", defaultAction: .proxy, entries: [
            "DOMAIN-SUFFIX,npm.community",
            "DOMAIN-SUFFIX,npmjs.com",
            "DOMAIN-SUFFIX,npmjs.org"
        ]),
        RelayRulePreset(id: "onedrive", title: "OneDrive", defaultAction: .proxy, entries: [
            "DOMAIN-SUFFIX,1drv.com",
            "DOMAIN-SUFFIX,1drv.ms",
            "DOMAIN-SUFFIX,livefilestore.com",
            "DOMAIN-SUFFIX,onedrive.co",
            "DOMAIN-SUFFIX,onedrive.co.uk",
            "DOMAIN-SUFFIX,onedrive.com",
            "DOMAIN-SUFFIX,onedrive.eu",
            "DOMAIN-SUFFIX,onedrive.net",
            "DOMAIN-SUFFIX,onedrive.org",
            "DOMAIN-SUFFIX,onedrive.live.com",
            "DOMAIN-SUFFIX,storage.live.com"
        ])
    ]
}

extension RelayLibrary {
    var effectiveRules: [String] {
        var result = rules.map(\.wire)
        for preset in RelayRulePreset.all {
            if let action = presetActions[preset.id] { result += preset.wire(action: action) }
        }
        let excluded = Set(excludedRules)
        var importedFallback: String?
        for source in sources {
            let originals = source.originalRules ?? source.rules
            for (index, rule) in source.rules.enumerated() {
                let original = originals.indices.contains(index) ? originals[index] : rule
                guard !excluded.contains(original) else { continue }
                if rule.hasPrefix("MATCH,") {
                    importedFallback = importedFallback ?? rule
                    break
                }
                result.append(rule)
            }
        }
        result += appendedRules.map(\.wire)
        if importedFallback == nil {
            result += ["DOMAIN,localhost,DIRECT", "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
                       "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve", "IP-CIDR,172.16.0.0/12,DIRECT,no-resolve",
                       "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve"]
        }
        result.append(fallback.map { "MATCH," + $0.wire } ?? importedFallback ?? "MATCH,SHOUBIAN")
        return result
    }

    /// 默认应走直连但被设为代理或拦截的预设（例如误将「国内通用」或「局域网」设为代理，会导致国内与内网流量全走代理）。
    var misconfiguredDirectPresets: [RelayRulePreset] {
        RelayRulePreset.all.filter { preset in
            guard preset.defaultAction == .direct, let action = presetActions[preset.id] else { return false }
            return action != .direct
        }
    }

    /// 当前是否配置了至少一条主动直连规则（自定义规则、已启用的直连预设或订阅内的直连规则）。
    var hasConfiguredDirectRouting: Bool {
        if rules.contains(where: { $0.action == .direct }) || appendedRules.contains(where: { $0.action == .direct }) {
            return true
        }
        if presetActions.values.contains(.direct) { return true }
        let excluded = Set(excludedRules)
        for source in sources {
            let originals = source.originalRules ?? source.rules
            for (index, rule) in source.rules.enumerated() {
                let original = originals.indices.contains(index) ? originals[index] : rule
                guard !excluded.contains(original), !rule.hasPrefix("MATCH,") else { continue }
                if rule.contains(",DIRECT") { return true }
            }
        }
        return false
    }
}
