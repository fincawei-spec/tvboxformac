import Foundation

public struct HTTPRequest: Sendable {
    public var url: String
    public var method: String
    public var headers: [String: String]
    public var body: Data?
    public var timeout: TimeInterval

    public init(
        url: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 15
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

public struct HTTPResponse: Sendable {
    public var data: Data
    public var statusCode: Int
    public var headers: [String: String]
    public var finalURL: URL?

    public init(data: Data, statusCode: Int, headers: [String: String] = [:], finalURL: URL? = nil) {
        self.data = data
        self.statusCode = statusCode
        self.headers = headers
        self.finalURL = finalURL
    }

    public var contentType: String? {
        headers.first { $0.key.lowercased() == "content-type" }?.value
    }

    /// 自动识别 UTF-8 / GBK / Big5。
    public var text: String {
        TextDecoder.decode(data: data, contentType: contentType)
    }
}

public protocol HTTPClient: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public enum TextDecoder {
    private static let gb18030 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
    )
    private static let big5 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)
        )
    )

    public static func decode(data: Data, contentType: String?) -> String {
        let charset = contentType?
            .lowercased()
            .components(separatedBy: "charset=")
            .last?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let charset, charset.contains("gb") || charset.contains("gbk") {
            if let text = String(data: data, encoding: gb18030) { return text }
        }
        if let charset, charset.contains("big5") {
            if let text = String(data: data, encoding: big5) { return text }
        }

        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: gb18030) { return text }
        if let text = String(data: data, encoding: big5) { return text }
        return String(decoding: data, as: UTF8.self)
    }
}

public final class URLSessionHTTPClient: HTTPClient, @unchecked Sendable {
    public static let shared = URLSessionHTTPClient()

    public static let defaultUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 " +
        "(KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    private let session: URLSession
    private let syncSession: URLSession

    public init(timeout: TimeInterval = 15) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = [
            "Accept": "*/*",
            "Accept-Language": "zh-CN,zh-Hans;q=0.9"
        ]
        session = URLSession(configuration: configuration)

        let syncConfiguration = URLSessionConfiguration.ephemeral
        syncConfiguration.timeoutIntervalForRequest = timeout
        syncConfiguration.timeoutIntervalForResource = 30
        syncConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        syncSession = URLSession(configuration: syncConfiguration)
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let urlRequest = try makeURLRequest(request)
        let (data, response) = try await session.data(for: urlRequest)
        return makeResponse(data: data, response: response)
    }

    /// 供 JavaScript 蜘蛛的同步 `req()` 使用。
    public func sendSync(_ request: HTTPRequest) throws -> HTTPResponse {
        let urlRequest = try makeURLRequest(request)
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<HTTPResponse, Error> = .failure(TVBoxError.timeout)

        let task = syncSession.dataTask(with: urlRequest) { data, response, error in
            if let error {
                result = .failure(error)
            } else {
                result = .success(self.makeResponse(data: data ?? Data(), response: response))
            }
            semaphore.signal()
        }
        task.resume()

        let deadline = DispatchTime.now() + request.timeout + 1
        if semaphore.wait(timeout: deadline) == .timedOut {
            task.cancel()
            throw TVBoxError.timeout
        }
        return try result.get()
    }

    private func makeURLRequest(_ request: HTTPRequest) throws -> URLRequest {
        var urlString = request.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if urlString.hasPrefix("//") { urlString = "https:" + urlString }
        guard let url = URL(string: urlString) else {
            throw TVBoxError.badURL(request.url)
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        urlRequest.timeoutInterval = request.timeout
        urlRequest.httpBody = request.body
        urlRequest.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        for (key, value) in request.headers where !key.isEmpty {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        return urlRequest
    }

    private func makeResponse(data: Data, response: URLResponse?) -> HTTPResponse {
        let http = response as? HTTPURLResponse
        var headers: [String: String] = [:]
        http?.allHeaderFields.forEach { key, value in
            if let key = key as? String, let value = value as? String {
                headers[key] = value
            }
        }
        return HTTPResponse(
            data: data,
            statusCode: http?.statusCode ?? 200,
            headers: headers,
            finalURL: http?.url
        )
    }
}

public enum URLHelper {
    /// 拼接 query，自动判断 ? 还是 &。
    public static func appendQuery(_ base: String, _ query: String) -> String {
        guard !query.isEmpty else { return base }
        if base.contains("?") {
            return base.hasSuffix("?") || base.hasSuffix("&") ? base + query : base + "&" + query
        }
        return base + "?" + query
    }

    public static func encodeQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    public static func resolve(_ base: String, _ relative: String) -> String {
        let relative = relative.trimmingCharacters(in: .whitespacesAndNewlines)
        if relative.isEmpty { return base }
        if relative.hasPrefix("http://") || relative.hasPrefix("https://") { return relative }
        if relative.hasPrefix("//") { return "https:" + relative }
        guard let baseURL = URL(string: base) else { return relative }
        if relative.hasPrefix("/") {
            var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
            components?.path = relative
            components?.query = nil
            return components?.string ?? relative
        }
        return URL(string: relative, relativeTo: baseURL)?.absoluteString ?? relative
    }

    public static func host(of url: String) -> String {
        URL(string: url)?.host ?? ""
    }
}
