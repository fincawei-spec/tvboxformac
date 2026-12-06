import Foundation
import TVBoxCore

/// 命令行验收器：在只有 Command Line Tools（没有 XCTest）的机器上跑同一套断言。
/// 用法：swift run TVBoxCheck [夹具目录]
/// 夹具目录默认取 Tests/TVBoxCoreTests/Fixtures。

final class MockHTTP: SyncHTTPClient, @unchecked Sendable {
    var handlers: [(String, String)] = []

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try sendSync(request)
    }

    func sendSync(_ request: HTTPRequest) throws -> HTTPResponse {
        // 注意：Foundation 里 String.contains("") 返回 false（走 NSString 语义），
        // 所以空 needle 要单独当作“匹配所有”处理，不能依赖 contains。
        for (needle, body) in handlers where needle.isEmpty || request.url.contains(needle) {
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

struct Checker {
    var passed = 0
    var failed = 0
    var failures: [String] = []

    mutating func check(_ condition: Bool, _ label: String) {
        if condition {
            passed += 1
        } else {
            failed += 1
            failures.append(label)
            print("  ✗ \(label)")
        }
    }

    mutating func equal<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
        check(actual == expected, "\(label)（期望 \(expected)，实际 \(actual)）")
    }
}

let fileManager = FileManager.default
let defaultFixtures = URL(fileURLWithPath: fileManager.currentDirectoryPath)
    .appendingPathComponent("Tests/TVBoxCoreTests/Fixtures")
let fixturesDir = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : defaultFixtures

func fixture(_ name: String, _ ext: String) throws -> String {
    let url = fixturesDir.appendingPathComponent("\(name).\(ext)")
    guard fileManager.fileExists(atPath: url.path) else {
        throw TVBoxError.decoding("缺少夹具 \(url.path)")
    }
    return try String(contentsOf: url, encoding: .utf8)
}

func makeSite(key: String = "test", type: Int = 0, api: String, ext: JSONValue? = nil) -> Site {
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

let demoRule = """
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

@main
struct Main {
    static func main() async {
        var c = Checker()
        print("夹具目录：\(fixturesDir.path)\n")

        do {
            try await run(&c)
        } catch {
            c.check(false, "未捕获错误：\(error)")
        }

        print("")
        if c.failed == 0 {
            print("✅ 全部通过（\(c.passed) 项断言）")
            exit(0)
        } else {
            print("❌ \(c.failed) 项失败，\(c.passed) 项通过")
            for line in c.failures { print("   - \(line)") }
            exit(1)
        }
    }

    static func run(_ c: inout Checker) async throws {
        try await checkConfig(&c)
        await checkCMSJSON(&c)
        await checkCMSXML(&c)
        checkPlayURLs(&c)
        try checkLive(&c)
        await checkJSEngine(&c)
        checkParserWrap(&c)
        try checkStorage(&c)
    }

    // MARK: - 配置

    static func checkConfig(_ c: inout Checker) async throws {
        print("· 配置解析")
        let result = try ConfigParser.parse(data: Data(try fixture("config_m", "json").utf8))
        c.equal(result.config.sites.count, 21, "站点数量")
        c.equal(result.config.lives.count, 2, "直播源数量")
        c.equal(result.config.parses.count, 6, "解析接口数量")
        c.check(result.config.sites.first?.kind == .csp, "首个站点为 csp 类型")
        c.check(result.config.sites.first?.isNativeSupported == false, "csp 站点标记为不支持")
        c.check(result.config.spider?.contains("Bee.jar") == true, "spider 指向 Bee.jar")
        c.equal(result.config.parses.first?.type, 0, "首个解析接口 type=0")

        let supported = result.config.sites.filter(\.isNativeSupported).count
        let cms = result.config.sites.filter { $0.kind == .cms }.count
        print("  站点构成：共 \(result.config.sites.count)，CMS 直连 \(cms)，原生可用 \(supported)")

        let loose = #"{"sites":[{"key":"a","name":"A","type":"0","api":"https://x/api.php/provide/vod/","searchable":"1","ext":{"k":"v"}}]}"#
        let looseResult = try ConfigParser.parse(data: Data(loose.utf8))
        if let site = looseResult.config.sites.first {
            c.equal(site.type, 0, "宽松 type 解析")
            c.check(site.kind == .cms, "宽松 type 归为 cms")
            c.check(site.searchable, "宽松 searchable 解析")
            c.equal(site.ext?.objectValue?["k"], .string("v"), "ext 对象保留")
        } else {
            c.check(false, "宽松配置缺少站点")
        }
    }

    // MARK: - CMS JSON

    static func checkCMSJSON(_ c: inout Checker) async {
        print("· CMS JSON")
        let http = MockHTTP()
        do {
            http.handlers = [
                ("ac=list", #"{"class":[{"type_id":1,"type_name":"电影"},{"type_id":2,"type_name":"电视剧"}]}"#),
                ("ac=videolist&t=1&pg=1", try fixture("cms_list", "json"))
            ]
            let provider = CMSProvider(site: makeSite(api: "https://cms.example/api.php/provide/vod/"), http: http)

            let categories = try await provider.categories()
            c.equal(categories.map(\.name), ["电影", "电视剧"], "分类列表")

            let page = try await provider.list(category: "1", page: 1)
            c.equal(page.items.count, 2, "列表条数")
            c.equal(page.pageCount, 5, "总页数")
            c.equal(page.items.first?.name, "测试影片", "首条名称")
            c.equal(page.items.first?.remarks, "HD", "首条备注")
            c.equal(page.items.last?.pic, "https://img.example/2.jpg", "末条封面")
            c.check(page.hasMore, "还有下一页")

            http.handlers = [("ac=videolist&ids=100", try fixture("cms_list", "json"))]
            let detail = try await provider.detail(id: "100")
            c.equal(detail.summary.name, "测试影片", "详情名称")
            c.check(!detail.content.contains("<p>"), "简介已去除 HTML 标签")
            c.equal(detail.playSources.count, 2, "线路数量")
            c.equal(detail.playSources[0].name, "l1", "首线路名称")
            c.equal(detail.playSources[0].episodes.count, 2, "首线路集数")
            c.equal(detail.playSources[1].episodes.first?.url, "https://v.example/b/1.m3u8", "次线路首集地址")

            let play = try await provider.play(
                source: detail.playSources[0],
                episode: detail.playSources[0].episodes[0]
            )
            c.equal(play.url, detail.playSources[0].episodes[0].url, "直链播放地址")
            c.check(!play.isLive, "点播不标记为直播")
        } catch {
            c.check(false, "CMS JSON 异常：\(error)")
        }
    }

    // MARK: - CMS XML

    static func checkCMSXML(_ c: inout Checker) async {
        print("· CMS XML")
        do {
            let xml = try fixture("cms_xml", "xml")
            let http = MockHTTP()
            http.handlers = [("", xml)]
            let provider = CMSProvider(
                site: makeSite(api: "https://cms.example/api.php/provide/vod/at/xml/"),
                http: http
            )

            let categories = try await provider.categories()
            c.equal(categories.map(\.name), ["电影", "电视剧"], "XML 分类")

            let page = try await provider.list(category: "1", page: 1)
            c.equal(page.items.count, 1, "XML 列表条数")
            c.equal(page.items.first?.name, "测试影片", "XML 列表名称")
            c.equal(page.items.first?.remarks, "HD", "XML 列表备注")

            let detail = try await provider.detail(id: "100")
            c.equal(detail.playSources.count, 1, "XML 线路数量")
            c.equal(detail.playSources[0].name, "line1", "XML 线路名（取 dd flag）")
            c.equal(detail.playSources[0].episodes.count, 2, "XML 集数")
            c.equal(detail.playSources[0].episodes[1].url, "https://v.example/a/2.m3u8", "XML 第二集地址")
        } catch {
            c.check(false, "CMS XML 异常：\(error)")
        }
    }

    // MARK: - 播放地址

    static func checkPlayURLs(_ c: inout Checker) {
        print("· 播放地址解析")
        let sources = PlayURLParser.sources(
            from: "a$$$b",
            url: "第1集$http://x/1.m3u8#第2集$http://x/2.m3u8$$$HD$http://y/1.mp4"
        )
        c.equal(sources.count, 2, "多线路拆分")
        c.equal(sources[0].name, "a", "线路 a 名称")
        c.equal(sources[0].episodes.count, 2, "线路 a 集数")
        c.equal(sources[1].episodes.first?.name, "HD", "线路 b 首集名称")
        c.check(PlayURLParser.isDirectMedia("http://x/a.m3u8?token=1"), "m3u8 判定为直链")
        c.check(!PlayURLParser.isDirectMedia("https://page.example/vod/1.html"), "网页不算直链")
    }

    // MARK: - 直播

    static func checkLive(_ c: inout Checker) throws {
        print("· 直播源")
        let txt = try fixture("live", "txt")
        let channels = LiveParser.parse(text: txt, sourceName: "测试直播")
        c.equal(channels.count, 3, "txt 频道数")
        c.equal(channels[0].group, "央视频道", "txt 首个分组")
        c.equal(channels[2].name, "湖南卫视", "txt 末频道名称")
        c.equal(channels[2].url, "http://live.example/hunan.m3u8", "txt 多地址取首个")

        let m3u = try fixture("live", "m3u")
        let playlist = LiveParser.parse(text: m3u, sourceName: "M3U")
        c.equal(playlist.count, 2, "m3u 频道数")
        c.equal(playlist[0].name, "CCTV-1 综合", "m3u 频道名")
        c.equal(playlist[0].logo, "http://logo/1.png", "m3u 台标")
        c.equal(playlist[1].group, "卫视", "m3u 分组")
    }

    // MARK: - JS 蜘蛛

    static func checkJSEngine(_ c: inout Checker) async {
        print("· JS 蜘蛛（drpy）")
        do {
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
            c.equal(categories.map(\.name), ["电影", "剧集"], "JS 分类")
            c.equal(categories.first?.id, "1", "JS 分类 id")

            let page = try await engine.category(tid: "1", page: 1)
            c.equal(page.items.count, 1, "JS 列表条数")
            c.equal(page.items.first?.name, "片名A", "JS 列表名称")
            c.equal(page.items.first?.remarks, "更新至2集", "JS 列表备注")
            c.equal(page.items.first?.pic, "https://demo.test/img/a.jpg", "JS 封面补全为绝对地址")
        } catch {
            c.check(false, "JS 引擎异常：\(error)")
        }
    }

    // MARK: - 解析接口包装

    static func checkParserWrap(_ c: inout Checker) {
        print("· 解析接口包装")
        let parses = [
            ParseSource(name: "普通解析", type: 1, url: "https://jx.example/other.php"),
            ParseSource(name: "网页解析", type: 0, url: "https://jx.example/jx.php")
        ]

        let wrapped = JSProvider.makePlayInfo(
            url: "https://vip.example/v.m3u8?a=1&b=2",
            headers: ["Referer": "https://vip.example/"],
            needsParse: true,
            parses: parses
        )
        c.equal(wrapped.parser, "https://jx.example/jx.php", "选中 type=0 的解析接口")
        c.check(wrapped.url.hasPrefix("https://jx.example/jx.php?url="), "解析地址前缀")
        c.check(wrapped.url.contains("a%3D1%26b%3D2"), "目标地址完整转义")
        c.equal(wrapped.headers["Referer"], "https://vip.example/", "请求头保留")

        let withQuery = JSProvider.makePlayInfo(
            url: "https://vip.example/v.m3u8",
            headers: [:],
            needsParse: true,
            parses: [ParseSource(name: "带参", type: 0, url: "https://jx.example/jx.php?token=abc")]
        )
        c.check(
            withQuery.url.hasPrefix("https://jx.example/jx.php?token=abc"),
            "解析接口自带参数时不再补 ?url="
        )

        let direct = JSProvider.makePlayInfo(
            url: "https://vip.example/v.m3u8",
            headers: [:],
            needsParse: false,
            parses: parses
        )
        c.check(direct.parser == nil, "无需解析时直连")
        c.equal(direct.url, "https://vip.example/v.m3u8", "直连地址不被改写")

        let noParser = JSProvider.makePlayInfo(
            url: "https://vip.example/v.m3u8",
            headers: [:],
            needsParse: true,
            parses: [ParseSource(name: "只有普通", type: 1, url: "https://jx.example/other.php")]
        )
        c.check(noParser.parser == nil, "没有 type=0 接口时退化为直连")
    }

    // MARK: - 存储

    static func checkStorage(_ c: inout Checker) throws {
        print("· 本地存储")
        let dir = fileManager.temporaryDirectory
            .appendingPathComponent("tvbox-check-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: dir) }

        let store = DiskStore(root: dir)
        let library = Library(store: store)

        let video = VideoSummary(
            vodId: "100",
            name: "测试影片",
            pic: "https://img.example/1.jpg",
            remarks: "HD",
            year: "2024",
            area: "大陆",
            typeName: "动作",
            siteKey: "s1",
            siteName: "测试源"
        )
        let record = WatchRecord(
            siteKey: "s1",
            siteName: "测试源",
            video: video,
            sourceName: "l1",
            sourceIndex: 0,
            episodeIndex: 1,
            episodeName: "第2集",
            position: 123,
            duration: 1400
        )
        library.recordWatch(record)
        let loaded = library.watchRecord(siteKey: "s1", vodId: "100")
        c.equal(loaded?.episodeName, "第2集", "续播记录集数")
        c.equal(loaded?.position, 123, "续播进度")
        c.check(abs((loaded?.progress ?? 0) - 123.0 / 1400.0) < 0.0001, "续播进度比例")
        c.check(library.history.contains { $0.video.vodId == "100" }, "历史记录可列出")

        library.toggleFavorite(siteKey: "s1", siteName: "测试源", video: video)
        c.check(library.isFavorite(siteKey: "s1", vodId: "100"), "收藏写入")
        library.toggleFavorite(siteKey: "s1", siteName: "测试源", video: video)
        c.check(!library.isFavorite(siteKey: "s1", vodId: "100"), "再次收藏即取消")

        // 重新打开库，确认落盘后能读回。
        let reopened = Library(store: DiskStore(root: dir))
        c.check(reopened.history.contains { $0.video.vodId == "100" }, "历史记录已落盘")
    }
}
