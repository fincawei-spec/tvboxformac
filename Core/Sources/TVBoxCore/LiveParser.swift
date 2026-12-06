import Foundation

/// 直播源解析：支持 TVBox 的 `txt`（`频道名,url` + `分组,#genre#`）
/// 以及标准 `m3u/m3u8` 播放列表。
public enum LiveParser {

    public static func parse(text: String, sourceName: String) -> [LiveChannel] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.hasPrefix("#EXTM3U") || trimmed.contains("#EXTINF") {
            return parseM3U(text, sourceName: sourceName)
        }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let json = parseJSON(text, sourceName: sourceName) { return json }
        }
        return parseText(text, sourceName: sourceName)
    }

    // MARK: - txt

    private static func parseText(_ text: String, sourceName: String) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var group = "默认"

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.contains("#genre#") {
                let name = line.components(separatedBy: ",").first?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                if !name.isEmpty { group = name }
                continue
            }
            guard !line.hasPrefix("#") else { continue }
            guard let comma = line.firstIndex(of: ",") else { continue }

            let name = String(line[line.startIndex..<comma]).trimmingCharacters(in: .whitespaces)
            let rest = String(line[line.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !rest.isEmpty else { continue }

            // 多线路用 # 分隔，这里取第一条可用地址
            let url = rest.components(separatedBy: "#")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty && ($0.hasPrefix("http") || $0.hasPrefix("rtmp") || $0.hasPrefix("rtsp") || $0.hasPrefix("p3p")) }
                ?? rest.components(separatedBy: "#").first ?? rest

            guard !url.isEmpty else { continue }
            channels.append(LiveChannel(
                name: name, url: url, logo: nil, group: group, sourceName: sourceName
            ))
        }
        return channels
    }

    // MARK: - m3u

    private static func parseM3U(_ text: String, sourceName: String) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var pending: (name: String, logo: String?, group: String)?

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("#EXTINF") {
                let attrs = attributes(in: line)
                var title = line
                if let comma = line.lastIndex(of: ",") {
                    title = String(line[line.index(after: comma)...])
                }
                // 逗号后是给人看的频道名，优先用它；没有再用 tvg-name。
                let display = title.trimmingCharacters(in: .whitespaces)
                let name = display.isEmpty
                    ? (attrs["tvg-name"] ?? "")
                    : display
                let logo = attrs["tvg-logo"]
                let group = attrs["group-title"].flatMap { $0.isEmpty ? nil : $0 } ?? "默认"
                pending = (name, logo, group)
                continue
            }

            guard !line.hasPrefix("#") else { continue }
            guard let info = pending else { continue }
            pending = nil

            channels.append(LiveChannel(
                name: info.name.isEmpty ? "未命名频道" : info.name,
                url: line,
                logo: info.logo,
                group: info.group,
                sourceName: sourceName
            ))
        }
        return channels
    }

    private static func attributes(in line: String) -> [String: String] {
        var result: [String: String] = [:]
        let pattern = "([a-zA-Z0-9_-]+)=\"([^\"]*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        for match in regex.matches(in: line, range: range) {
            guard match.numberOfRanges >= 3,
                  let keyRange = Range(match.range(at: 1), in: line),
                  let valueRange = Range(match.range(at: 2), in: line) else { continue }
            result[String(line[keyRange])] = String(line[valueRange])
        }
        return result
    }

    // MARK: - json

    private static func parseJSON(_ text: String, sourceName: String) -> [LiveChannel]? {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var groups: [[String: Any]] = []
        if let urls = root["urls"] as? [Any] {
            groups = urls.compactMap { $0 as? [String: Any] }
        } else if let lives = root["lives"] as? [Any] {
            groups = lives.compactMap { $0 as? [String: Any] }
        } else if root["channels"] != nil, let channels = root["channels"] as? [Any] {
            groups = channels.compactMap { $0 as? [String: Any] }
        }

        var result: [LiveChannel] = []
        for item in groups {
            // 形如 {"name":"分组","url":"http://..."} 的嵌套源此处只当作一个频道兜底
            let name = ConfigParser.anyString(item["name"]) ?? ""
            let url = ConfigParser.anyString(item["url"]) ?? ConfigParser.anyString(item["api"]) ?? ""
            if name.isEmpty || url.isEmpty { continue }
            if let channels = item["channels"] as? [Any] {
                for channel in channels {
                    guard let dict = channel as? [String: Any] else { continue }
                    let channelName = ConfigParser.anyString(dict["name"]) ?? ""
                    let channelURL = ConfigParser.anyString(dict["url"]) ?? ""
                    guard !channelName.isEmpty, !channelURL.isEmpty else { continue }
                    result.append(LiveChannel(
                        name: channelName,
                        url: channelURL,
                        logo: ConfigParser.anyString(dict["logo"]),
                        group: name,
                        sourceName: sourceName
                    ))
                }
            } else if url.hasPrefix("http") {
                result.append(LiveChannel(
                    name: name, url: url, logo: nil, group: "默认", sourceName: sourceName
                ))
            }
        }
        return result.isEmpty ? nil : result
    }
}
