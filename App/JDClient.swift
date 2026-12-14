import Foundation
import WebKit

/// 京东物流官方接口（jdl.com）。
/// 官网接口有 WAF，直接 HTTP 请求会被拦；改在 App 内 WebView 同源 fetch，
/// 用手机网络 + 浏览器指纹，登录态也共用同一 WebView。
@MainActor
final class JDClient: NSObject {
    static let shared = JDClient()
    let webView: WKWebView
    private var loaded = false
    private var lastCookieNames: [String] = []
    private var loadContinuation: CheckedContinuation<Void, Error>?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700),
                            configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.customUserAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    }

    func ensureLoaded(host: String = "www.jdl.com") async throws {
        if loaded, webView.url?.host == host { return }
        let url = host == "kd.jd.com"
            ? "https://kd.jd.com/express/index.html"
            : "https://www.jdl.com/orderSearch/"
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            loadContinuation = cont
            webView.load(URLRequest(url: URL(string: url)!))
        }
        loaded = true
    }

    private func fetchJSON(path: String, body: Any) async throws -> Any {
        var lastError: Error?
        for host in ["www.jdl.com"] {
            do {
                return try await fetchJSON(path: path, body: body, host: host)
            } catch {
                lastError = error
                loaded = false
            }
        }
        throw lastError ?? MtopError.api("京东接口调用失败")
    }

    private func fetchJSON(path: String, body: Any, host: String) async throws -> Any {
        try await ensureLoaded(host: host)
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        let bodyString = String(data: bodyData, encoding: .utf8) ?? "[]"
        let js = """
        try {
          let jsToken = '';
          const pin = pinArg || '';
          try {
            jsToken = await new Promise(resolve => {
              if (typeof window.getJsToken === 'function') {
                window.getJsToken(e => resolve((e && e.jsToken) || ''), 3000);
                setTimeout(() => resolve(''), 3500);
              } else { resolve(''); }
            });
          } catch (e) {}
          const resp = await fetch('https://api.jdl.com' + path, {
            method: 'POST',
            headers: {
              'Content-Type': 'application/json',
              'access': 'JDWL-GW',
              'hostsource': 'JDWL-GW',
              'source-client': '4',
              'jfe-cgi-flow': 'EXP_PC_V1.0.0_186e0b9',
              'js-token': jsToken,
              'LOP-DN': 'jdwl.com'
            },
            credentials: 'include',
            body: body.replace('__PIN__', pin)
          });
          const text = await resp.text();
          return JSON.stringify({status: resp.status, url: location.href, text: text});
        } catch (e) {
          return JSON.stringify({error: String(e), url: location.href});
        }
        """
        let result = try await webView.callAsyncJavaScript(
            js, arguments: ["path": path, "body": bodyString, "pinArg": await currentPin()],
            in: nil, contentWorld: .page)
        guard let text = result as? String,
              let data = text.data(using: .utf8),
              let wrapper = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw MtopError.api("京东接口无响应（\(host)）")
        }
        if let jsError = wrapper["error"] as? String {
            throw MtopError.api("京东接口请求失败（\(host)）：\(jsError)")
        }
        let status = (wrapper["status"] as? NSNumber)?.intValue ?? 0
        let bodyText = wrapper["text"] as? String ?? ""
        guard let bodyData = bodyText.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: bodyData) else {
            throw MtopError.api("京东接口返回非 JSON（\(host) HTTP \(status)）：\(String(bodyText.prefix(120)))")
        }
        return json
    }

    private func currentPin() async -> String {
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        lastCookieNames = cookies.map { $0.name }.sorted()
        return cookies.first { $0.name == "pt_pin" }?.value
            .removingPercentEncoding ?? ""
    }

    // MARK: - 官方轨迹（免登录）

    func trace(mailNo: String) async throws -> [TraceNode] {
        let json = try await fetchJSON(
            path: "/waybill/trackNoPinNew",
            body: [["waybillCodes": mailNo, "groupFlag": true]])
        let nodes = Self.extractNodes(json)
        if nodes.isEmpty {
            let msg = Self.findString(json, keys: ["msg", "message"])
            throw MtopError.api(msg.isEmpty ? "京东官方未查到轨迹" : msg)
        }
        return nodes.sorted { $0.time > $1.time }
    }

    // MARK: - 账号包裹（需在 JDView 登录京东）

    func accountParcels() async throws -> [ParcelItem] {
        let now = Date()
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let end = fmt.string(from: now)
        let start = fmt.string(from: now.addingTimeInterval(-180 * 86400))
        func body(operator op: String, medium: Any?, full: Bool) -> [[String: Any]] {
            var channel: [String: Any] = ["versionRequest": 0, "businessEntry": "801"]
            if let medium { channel["orderMedium"] = medium }
            let base: [String: Any] = full ? [
                "searchKey": "", "currentSearchType": 1,
                "searchTypeList": [1, 2, 3, 4],
                "cusOrderStatuss": [] as [Any],
                "startReceivedTime": start, "endReceivedTime": end,
                "operateLabels": [] as [Any]
            ] : [:]
            return [[
                "operator": op, "channelInfo": channel,
                "baseCondition": base,
                "financeCondition": ["settlementTypes": [] as [Any]],
                "pageInfo": ["pageNum": 1, "pageSize": 50],
                "extendProps": ["volumeUnit": "M3", "version": 1]
            ]]
        }
        var lastError = ""
        for variant in [
            body(operator: "__PIN__", medium: "1", full: true),
            body(operator: "__PIN__", medium: nil, full: false),
            body(operator: "", medium: nil, full: false),
            body(operator: "__PIN__", medium: 1, full: true),
            body(operator: "", medium: "1", full: true),
        ] {
            let json = try await fetchJSON(path: "/order/searchOrderEnhance", body: variant)
            guard let dict = json as? [String: Any] else { continue }
            var items: [ParcelItem] = []
            for key in ["receiveData", "sendData"] {
                items += Self.extractParcels(dict[key], isReceive: key == "receiveData")
            }
            if !items.isEmpty { return items }
            let code = Self.findString(json, keys: ["zh_desc", "en_desc", "message", "msg"])
            lastError = "code=\(code) keys=[\(dict.keys.sorted().joined(separator: ","))]"
            if dict["error_response"] == nil { break }
        }
        throw MtopError.api("未获取到京东包裹 \(lastError)")
    }

    // MARK: - 通用解析（字段未实测，递归找节点/包裹）

    static func extractNodes(_ value: Any, depth: Int = 0) -> [TraceNode] {
        guard depth < 8 else { return [] }
        if let list = value as? [Any] {
            var nodes: [TraceNode] = []
            for item in list {
                if let d = item as? [String: Any] {
                    let time = str(d, "operateTime", "time", "dateTime",
                                   "createTime", "trackTime", "nodeTime")
                    let text = str(d, "content", "desc", "description",
                                   "remark", "trackContent", "statusDesc", "msg")
                    if !time.isEmpty, !text.isEmpty, time.count >= 10 {
                        nodes.append(TraceNode(time: time, text: text))
                        continue
                    }
                }
                nodes += extractNodes(item, depth: depth + 1)
            }
            return nodes
        }
        if let dict = value as? [String: Any] {
            for v in dict.values {
                let found = extractNodes(v, depth: depth + 1)
                if !found.isEmpty { return found }
            }
        }
        return []
    }

    static func extractParcels(_ value: Any?, isReceive: Bool) -> [ParcelItem] {
        guard let value else { return [] }
        var result: [ParcelItem] = []
        func walk(_ v: Any, depth: Int) {
            guard depth < 8 else { return }
            if let list = v as? [Any] {
                for item in list { walk(item, depth: depth + 1) }
            } else if let d = v as? [String: Any] {
                let mailNo = str(d, "waybillCode", "waybillNo", "mailNo", "deliveryId")
                if !mailNo.isEmpty {
                    let status = str(d, "orderStatusName", "orderStatusDesc", "statusDesc", "waybillStatusDesc")
                    result.append(ParcelItem(
                        mailNo: mailNo,
                        company: "京东快递",
                        status: status,
                        title: (isReceive ? "京东收件 " : "京东寄件 ") + mailNo,
                        station: str(d, "stationName"),
                        pickupCode: str(d, "pickupCode"),
                        statusCode: str(d, "orderStatus", "status"),
                        latest: str(d, "lastTrackContent", "latestContent"),
                        time: str(d, "createTime", "orderTime")))
                    return
                }
                for item in d.values { walk(item, depth: depth + 1) }
            }
        }
        walk(value, depth: 0)
        return result
    }

    static func findString(_ value: Any, keys: [String], depth: Int = 0) -> String {
        guard depth < 5 else { return "" }
        if let dict = value as? [String: Any] {
            for key in keys {
                if let v = dict[key] as? String, !v.isEmpty { return v }
            }
            for v in dict.values {
                let found = findString(v, keys: keys, depth: depth + 1)
                if !found.isEmpty { return found }
            }
        } else if let list = value as? [Any] {
            for v in list {
                let found = findString(v, keys: keys, depth: depth + 1)
                if !found.isEmpty { return found }
            }
        }
        return ""
    }

    static func str(_ dict: [String: Any], _ keys: String...) -> String {
        for key in keys {
            if let v = dict[key] as? String, !v.isEmpty { return v }
            if let v = dict[key] as? NSNumber { return v.stringValue }
        }
        return ""
    }
}

extension JDClient: WKNavigationDelegate {
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            loadContinuation?.resume()
            loadContinuation = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView,
                             didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            loadContinuation?.resume(throwing: error)
            loadContinuation = nil
        }
    }
}
