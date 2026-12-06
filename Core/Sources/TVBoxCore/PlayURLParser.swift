import Foundation

/// TVBox 的播放地址编码：`线路A$$$线路B` + `第1集$url#第2集$url`。
/// CMS 接口和 drpy 蜘蛛返回的格式一致，统一在这里解析。
public enum PlayURLParser {

    public static func sources(from: String?, url: String?) -> [PlaySource] {
        guard let url, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        let froms = (from ?? "")
            .components(separatedBy: "$$$")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let groups = url.components(separatedBy: "$$$")

        var result: [PlaySource] = []
        for (index, group) in groups.enumerated() {
            let name = index < froms.count && !froms[index].isEmpty
                ? froms[index]
                : "线路\(index + 1)"
            let episodes = episodes(from: group)
            if !episodes.isEmpty {
                result.append(PlaySource(name: name, episodes: episodes))
            }
        }
        return result
    }

    public static func episodes(from raw: String) -> [Episode] {
        var result: [Episode] = []
        for line in raw.components(separatedBy: "#") {
            let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let parts = line.components(separatedBy: "$")
            let name: String
            let url: String
            if parts.count >= 2 {
                name = parts[0].trimmingCharacters(in: .whitespaces)
                url = parts.dropFirst().joined(separator: "$")
            } else {
                name = "第\(result.count + 1)集"
                url = parts[0]
            }
            let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            result.append(Episode(
                name: name.isEmpty ? "第\(result.count + 1)集" : name,
                url: trimmed,
                index: result.count
            ))
        }
        return result
    }

    public static func isDirectMedia(_ url: String) -> Bool {
        let lower = url.lowercased()
        let extensions = [".m3u8", ".mp4", ".flv", ".mkv", ".mov", ".ts", ".avi", ".wmv", ".m4v", ".webm", ".mp3", ".m4a"]
        if extensions.contains(where: { lower.contains($0) }) { return true }
        if lower.hasPrefix("rtmp://") || lower.hasPrefix("rtsp://") { return true }
        return false
    }
}
