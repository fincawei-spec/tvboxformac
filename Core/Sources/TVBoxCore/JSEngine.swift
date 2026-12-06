import Foundation
import JavaScriptCore

public protocol SyncHTTPClient: HTTPClient {
    func sendSync(_ request: HTTPRequest) throws -> HTTPResponse
}

extension URLSessionHTTPClient: SyncHTTPClient {}

/// JavaScriptCore 支撑的 TVBox JS 蜘蛛宿主。
/// 运行时（cheerio + crypto-js + drpy2）打包在 `drpy-runtime.js`，
/// 宿主持有：同步 `req()`、`local` 存储，以及 `pdfh/pdfa/pd/joinUrl` 等解析助手。
public final class JSEngine: @unchecked Sendable {
    private let context: JSContext
    private let queue = DispatchQueue(label: "com.tvbox.jsengine", qos: .userInitiated)
    private let http: SyncHTTPClient

    public init(http: SyncHTTPClient = URLSessionHTTPClient.shared) throws {
        guard let context = JSContext() else {
            throw TVBoxError.script("无法创建 JavaScriptCore 上下文")
        }
        self.context = context
        self.http = http

        context.exceptionHandler = { _, exception in
            #if DEBUG
            if let exception {
                print("[JS] \(exception.toString() ?? "unknown exception")")
            }
            #endif
        }

        installHost()
        try loadRuntime()
    }

    // MARK: - 启动

    private func installHost() {
        let nativeReq: @convention(block) (String) -> String = { [weak self] payload in
            guard let self else {
                return #"{"error":"JS 引擎已释放"}"#
            }
            return self.handleRequest(payload)
        }
        context.setObject(nativeReq, forKeyedSubscript: "__nativeReq" as NSString)

        let localGet: @convention(block) (String) -> String? = { key in
            UserDefaults.standard.string(forKey: "tvbox.js.local." + key)
        }
        let localSet: @convention(block) (String, String) -> Void = { key, value in
            UserDefaults.standard.set(value, forKey: "tvbox.js.local." + key)
        }
        let localDelete: @convention(block) (String) -> Void = { key in
            UserDefaults.standard.removeObject(forKey: "tvbox.js.local." + key)
        }
        context.setObject(localGet, forKeyedSubscript: "__nativeLocalGet" as NSString)
        context.setObject(localSet, forKeyedSubscript: "__nativeLocalSet" as NSString)
        context.setObject(localDelete, forKeyedSubscript: "__nativeLocalDelete" as NSString)
    }

    private func loadRuntime() throws {
        guard let url = Bundle.module.url(forResource: "drpy-runtime", withExtension: "js") else {
            throw TVBoxError.script("drpy-runtime.js 资源缺失")
        }
        let source = try String(contentsOf: url, encoding: .utf8)
        context.evaluateScript(source)
        if let exception = context.exception {
            context.exception = nil
            throw TVBoxError.script(exception.toString() ?? "drpy 运行时加载失败")
        }
    }

    // MARK: - 同步网络桥

    private func handleRequest(_ payload: String) -> String {
        guard let data = payload.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return errorJSON("请求参数不是合法 JSON")
        }
        let url = ConfigParser.anyString(dict["url"]) ?? ""
        guard !url.isEmpty else { return errorJSON("请求地址为空") }

        let method = (ConfigParser.anyString(dict["method"]) ?? "GET").uppercased()
        var headers: [String: String] = [:]
        if let rawHeaders = dict["headers"] as? [String: Any] {
            for (key, value) in rawHeaders {
                if let text = ConfigParser.anyString(value) { headers[key] = text }
            }
        }
        let bodyText = ConfigParser.anyString(dict["body"])
        let timeoutMs = (dict["timeout"] as? Double) ?? 15000

        let request = HTTPRequest(
            url: url,
            method: method,
            headers: headers,
            body: bodyText?.data(using: .utf8),
            timeout: max(timeoutMs / 1000, 3)
        )

        do {
            let response = try http.sendSync(request)
            let result: [String: Any] = [
                "body": response.text,
                "status": response.statusCode,
                "headers": response.headers,
                "url": response.finalURL?.absoluteString ?? url
            ]
            return jsonString(result)
        } catch {
            return errorJSON(error.localizedDescription)
        }
    }

    private func errorJSON(_ message: String) -> String {
        jsonString(["error": message])
    }

    private func jsonString(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return #"{"error":"序列化失败"}"#
        }
        return text
    }

    // MARK: - 调用

    private func call(_ name: String, _ arguments: [Any] = []) async throws -> Any {
        let text: String = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard let api = self.context.objectForKeyedSubscript("__tvbox"),
                      let value = api.invokeMethod(name, withArguments: arguments) else {
                    continuation.resume(throwing: TVBoxError.script("脚本函数 \(name) 不存在"))
                    return
                }
                if let exception = self.context.exception {
                    self.context.exception = nil
                    continuation.resume(throwing: TVBoxError.script(exception.toString() ?? "脚本异常"))
                    return
                }
                continuation.resume(returning: value.toString() ?? "")
            }
        }

        guard let data = text.data(using: .utf8) else {
            throw TVBoxError.decoding("脚本返回空内容")
        }
        let object = try JSONSerialization.jsonObject(with: data)
        if let dict = object as? [String: Any], let message = dict["__error"] as? String {
            throw TVBoxError.script(message)
        }
        return object
    }

    // MARK: - 公共 API

    public func initialize(rule: String) async throws {
        _ = try await call("init", [rule])
    }

    public func home() async throws -> [Category] {
        guard let dict = try await call("home") as? [String: Any] else { return [] }
        let raw = (dict["class"] as? [Any]) ?? (dict["classes"] as? [Any]) ?? []
        return raw.compactMap { item in
            guard let item = item as? [String: Any] else { return nil }
            let name = ConfigParser.anyString(item["type_name"])
                ?? ConfigParser.anyString(item["name"]) ?? ""
            let id = ConfigParser.anyString(item["type_id"])
                ?? ConfigParser.anyString(item["id"]) ?? name
            guard !name.isEmpty else { return nil }
            return Category(id: id, name: name)
        }
    }

    public func homeVod() async throws -> [VideoSummary] {
        guard let dict = try await call("homeVod") as? [String: Any] else { return [] }
        return summaries(dict["list"])
    }

    public func category(tid: String, page: Int, filter: Bool = false, extend: String = "") async throws -> PagedVideos {
        guard let dict = try await call("category", [tid, page, filter, extend]) as? [String: Any] else {
            return PagedVideos(items: [], page: page, pageCount: page)
        }
        let pageCount = ConfigParser.intValue(dict["pagecount"]) ?? page
        return PagedVideos(
            items: summaries(dict["list"]),
            page: ConfigParser.intValue(dict["page"]) ?? page,
            pageCount: max(pageCount, page),
            total: ConfigParser.intValue(dict["total"])
        )
    }

    public func detail(id: String) async throws -> VideoDetail {
        guard let dict = try await call("detail", [id]) as? [String: Any],
              let list = dict["list"] as? [Any],
              let first = list.first as? [String: Any] else {
            throw TVBoxError.decoding("详情为空：\(id)")
        }

        var summary = summary(from: first) ?? VideoSummary(vodId: id, name: "")
        if summary.vodId.isEmpty { summary.vodId = id }
        var detail = VideoDetail(summary: summary)
        detail.content = stripHTML(ConfigParser.anyString(first["vod_content"]) ?? "")
        detail.actor = ConfigParser.anyString(first["vod_actor"]) ?? ""
        detail.director = ConfigParser.anyString(first["vod_director"]) ?? ""
        detail.playSources = PlayURLParser.sources(
            from: ConfigParser.anyString(first["vod_play_from"]),
            url: ConfigParser.anyString(first["vod_play_url"])
        )
        return detail
    }

    public func search(keyword: String, quick: Bool = false) async throws -> [VideoSummary] {
        guard let dict = try await call("search", [keyword, quick]) as? [String: Any] else { return [] }
        return summaries(dict["list"])
    }

    public struct PlayResult: Sendable {
        public var url: String
        public var headers: [String: String]
        public var needsParse: Bool
        public var jx: String?
    }

    public func play(flag: String, id: String, flags: [String] = []) async throws -> PlayResult {
        guard let dict = try await call("play", [flag, id, flags]) as? [String: Any] else {
            throw TVBoxError.decoding("play 返回为空")
        }
        let url = ConfigParser.anyString(dict["url"]) ?? id
        var headers: [String: String] = [:]
        if let raw = dict["header"] as? [String: Any] {
            for (key, value) in raw {
                if let text = ConfigParser.anyString(value) { headers[key] = text }
            }
        } else if let raw = dict["header"] as? String,
                  let data = raw.data(using: .utf8),
                  let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for (key, value) in parsed {
                if let text = ConfigParser.anyString(value) { headers[key] = text }
            }
        }
        let parse = ConfigParser.intValue(dict["parse"]) ?? 0
        return PlayResult(
            url: url,
            headers: headers,
            needsParse: parse == 1 && !PlayURLParser.isDirectMedia(url),
            jx: ConfigParser.anyString(dict["jx"])
        )
    }

    // MARK: - 映射

    private func summaries(_ raw: Any?) -> [VideoSummary] {
        guard let list = raw as? [Any] else { return [] }
        return list.compactMap { item in
            guard let dict = item as? [String: Any] else { return nil }
            return summary(from: dict)
        }
    }

    private func summary(from dict: [String: Any]) -> VideoSummary? {
        let name = ConfigParser.anyString(dict["vod_name"]) ?? ""
        guard !name.isEmpty else { return nil }
        return VideoSummary(
            vodId: ConfigParser.anyString(dict["vod_id"]) ?? "",
            name: name,
            pic: normalizePic(ConfigParser.anyString(dict["vod_pic"])),
            remarks: ConfigParser.anyString(dict["vod_remarks"]) ?? ConfigParser.anyString(dict["vod_note"]),
            year: ConfigParser.anyString(dict["vod_year"]),
            area: ConfigParser.anyString(dict["vod_area"]),
            typeName: ConfigParser.anyString(dict["vod_type_name"]) ?? ConfigParser.anyString(dict["type_name"])
        )
    }

    private func normalizePic(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        if value.hasPrefix("//") { return "https:" + value }
        return value
    }

    private func stripHTML(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        result = result.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "&nbsp;", with: " ")
        result = result.replacingOccurrences(of: "&amp;", with: "&")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
