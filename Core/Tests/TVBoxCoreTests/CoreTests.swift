import XCTest
@testable import TVBoxCore

final class MockHTTP: SyncHTTPClient, @unchecked Sendable {
    var handlers: [(String, String)] = []

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try sendSync(request)
    }

    func sendSync(_ request: HTTPRequest) throws -> HTTPResponse {
        for (needle, body) in handlers where request.url.contains(needle) {
            return HTTPResponse(
                data: Data(body.utf8),
                statusCode: 200,
                headers: ["Content-Type": "text/html; charset=utf-8"],
                finalURL: URL(string: request.url)
            )
        }
        return HTTPResponse(data: Data(), statusCode: 404)
    }
}

final class CoreTests: XCTestCase {

    private func fixture(_ name: String, _ ext: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") else {
            throw XCTSkip("缺少夹具 \(name).\(ext)")
        }
        return try Data(contentsOf: url)
    }

    private func makeSite(key: String = "test", type: Int = 0, api: String, ext: JSONValue? = nil) -> Site {
        Site(
            key: key,
            name: "测试源",
            type: type,
            api: api,
            ext: ext,
            searchable: true,
            quickSearch: true,
            filterable: false,
            playerType: 0,
            jar: nil
        )
    }

    // MARK: - 配置

    func testParseRealConfig() throws {
        let result = try ConfigParser.parse(data: fixture("config_m", "json"))
        XCTAssertEqual(result.config.sites.count, 21)
        XCTAssertEqual(result.config.lives.count, 2)
        XCTAssertEqual(result.config.parses.count, 6)
        XCTAssertEqual(result.config.sites.first?.kind, .csp)
        XCTAssertEqual(result.config.sites.first?.isNativeSupported, false)
        XCTAssertTrue(result.config.spider?.contains("Bee.jar") == true)
        XCTAssertEqual(result.config.parses.first?.type, 0)
    }

    func testConfigLooseTypes() throws {
        let json = #"{"sites":[{"key":"a","name":"A","type":"0","api":"https://x/api.php/provide/vod/","searchable":"1","ext":{"k":"v"}}]}"#
        let result = try ConfigParser.parse(data: Data(json.utf8))
        let site = try XCTUnwrap(result.config.sites.first)
        XCTAssertEqual(site.type, 0)
        XCTAssertEqual(site.kind, .cms)
        XCTAssertTrue(site.searchable)
        XCTAssertEqual(site.ext?.objectValue?["k"], .string("v"))
    }

    // MARK: - CMS JSON

    func testCMSJSONCategoriesAndList() async throws {
        let http = MockHTTP()
        http.handlers = [
            ("ac=list", #"{"class":[{"type_id":1,"type_name":"电影"},{"type_id":2,"type_name":"电视剧"}]}"#),
            ("ac=videolist&t=1&pg=1", String(data: try fixture("cms_list", "json"), encoding: .utf8) ?? "")
        ]
        let provider = CMSProvider(site: makeSite(api: "https://cms.example/api.php/provide/vod/"), http: http)

        let categories = try await provider.categories()
        XCTAssertEqual(categories.map(\.name), ["电影", "电视剧"])

        let page = try await provider.list(category: "1", page: 1)
        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(page.pageCount, 5)
        XCTAssertEqual(page.items.first?.name, "测试影片")
        XCTAssertEqual(page.items.first?.remarks, "HD")
        XCTAssertEqual(page.items.last?.pic, "https://img.example/2.jpg")
        XCTAssertTrue(page.hasMore)
    }

    func testCMSJSONDetail() async throws {
        let http = MockHTTP()
        let listBody = String(data: try fixture("cms_list", "json"), encoding: .utf8) ?? ""
        http.handlers = [("ac=videolist&ids=100", listBody)]
        let provider = CMSProvider(site: makeSite(api: "https://cms.example/api.php/provide/vod/"), http: http)

        let detail = try await provider.detail(id: "100")
        XCTAssertEqual(detail.summary.name, "测试影片")
        XCTAssertFalse(detail.content.contains("<p>"))
        XCTAssertEqual(detail.playSources.count, 2)
        XCTAssertEqual(detail.playSources[0].name, "l1")
        XCTAssertEqual(detail.playSources[0].episodes.count, 2)
        XCTAssertEqual(detail.playSources[1].episodes.first?.url, "https://v.example/b/1.m3u8")
    }

    // MARK: - CMS XML

    func testCMSXML() async throws {
        let xml = String(data: try fixture("cms_xml", "xml"), encoding: .utf8) ?? ""
        let http = MockHTTP()
        http.handlers = [("", xml)]
        let provider = CMSProvider(site: makeSite(api: "https://cms.example/api.php/provide/vod/at/xml/"), http: http)

        let categories = try await provider.categories()
        XCTAssertEqual(categories.map(\.name), ["电影", "电视剧"])

        let page = try await provider.list(category: "1", page: 1)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items.first?.name, "测试影片")
        XCTAssertEqual(page.items.first?.remarks, "HD")

        let detail = try await provider.detail(id: "100")
        XCTAssertEqual(detail.playSources.count, 1)
        XCTAssertEqual(detail.playSources[0].name, "line1")
        XCTAssertEqual(detail.playSources[0].episodes.count, 2)
        XCTAssertEqual(detail.playSources[0].episodes[1].url, "https://v.example/a/2.m3u8")
    }

    // MARK: - 播放地址

    func testPlayURLParser() {
        let sources = PlayURLParser.sources(
            from: "a$$$b",
            url: "第1集$http://x/1.m3u8#第2集$http://x/2.m3u8$$$HD$http://y/1.mp4"
        )
        XCTAssertEqual(sources.count, 2)
        XCTAssertEqual(sources[0].name, "a")
        XCTAssertEqual(sources[0].episodes.count, 2)
        XCTAssertEqual(sources[1].episodes.first?.name, "HD")
        XCTAssertTrue(PlayURLParser.isDirectMedia("http://x/a.m3u8?token=1"))
        XCTAssertFalse(PlayURLParser.isDirectMedia("https://page.example/vod/1.html"))
    }

    // MARK: - 直播

    func testLiveText() throws {
        let text = String(data: try fixture("live", "txt"), encoding: .utf8) ?? ""
        let channels = LiveParser.parse(text: text, sourceName: "测试直播")
        XCTAssertEqual(channels.count, 3)
        XCTAssertEqual(channels[0].group, "央视频道")
        XCTAssertEqual(channels[2].name, "湖南卫视")
        XCTAssertEqual(channels[2].url, "http://live.example/hunan.m3u8")
    }

    func testLiveM3U() throws {
        let text = String(data: try fixture("live", "m3u"), encoding: .utf8) ?? ""
        let channels = LiveParser.parse(text: text, sourceName: "M3U")
        XCTAssertEqual(channels.count, 2)
        XCTAssertEqual(channels[0].name, "CCTV-1 综合")
        XCTAssertEqual(channels[0].logo, "http://logo/1.png")
        XCTAssertEqual(channels[1].group, "卫视")
    }

    // MARK: - JS 蜘蛛

    private let demoRule = """
    var rule = {
        title: '测试源',
        host: 'https://demo.test',
        class_name: '电影&剧集',
        class_url: '1&2',
        url: '/list/fyclass-fypage.html',
        一级: 'div.item;a&&title;img&&src;.note&&Text;a&&href',
        searchable: 2,
        quickSearch: 0,
        headers: { 'User-Agent': 'MOBILE_UA' }
    };
    """

    func testJSEngineHomeAndCategory() async throws {
        let http = MockHTTP()
        http.handlers = [
            ("/list/1-1.html", """
            <html><body>
            <div class="item"><a title="片名A" href="/detail/9"><img src="/img/a.jpg"><span class="note">更新至2集</span></a></div>
            </body></html>
            """)
        ]
        let engine = try JSEngine(http: http)
        try await engine.initialize(rule: demoRule)

        let categories = try await engine.home()
        XCTAssertEqual(categories.map(\.name), ["电影", "剧集"])
        XCTAssertEqual(categories.first?.id, "1")

        let page = try await engine.category(tid: "1", page: 1)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items.first?.name, "片名A")
        XCTAssertEqual(page.items.first?.remarks, "更新至2集")
        XCTAssertEqual(page.items.first?.pic, "https://demo.test/img/a.jpg")
    }
}
