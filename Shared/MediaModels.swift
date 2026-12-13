import Foundation

enum MediaKind: String, Codable, CaseIterable, Identifiable {
    case image, video
    var id: String { rawValue }
    var title: String { self == .image ? "生成图片" : "生成视频" }
    var symbol: String { self == .image ? "photo.badge.plus" : "video.badge.plus" }
}

struct MediaOptions: Codable, Equatable {
    var imageModel = "chatgpt-image-latest"
    var imageSize = "1024x1024"
    var imageQuality = "auto"
    var videoModel = ""
    var videoSize = "720x1280"
    var videoSeconds = "4"

    mutating func update(_ value: Self, for kind: MediaKind) {
        if kind == .image {
            imageModel = value.imageModel
            imageSize = value.imageSize
            imageQuality = value.imageQuality
        } else {
            videoModel = value.videoModel
            videoSize = value.videoSize
            videoSeconds = value.videoSeconds
        }
    }
}

struct MediaDraft: Codable, Equatable {
    var prompt = ""
    var options = MediaOptions()
}

enum MediaFilter: String, CaseIterable, Identifiable {
    case all, images, videos, favorites
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "全部"
        case .images: "图片"
        case .videos: "视频"
        case .favorites: "收藏"
        }
    }

    func includes(_ record: MediaRecord) -> Bool {
        switch self {
        case .all: true
        case .images: record.kind == .image
        case .videos: record.kind == .video
        case .favorites: record.isFavorite
        }
    }
}

struct MediaPromptTemplate: Identifiable {
    let id: String
    let title: String
    let prompt: String

    static func templates(for kind: MediaKind) -> [Self] {
        switch kind {
        case .image: [
            Self(id: "lunar-garden", title: "月球花园",
                 prompt: "月球上的玻璃温室花园，窗外是蓝色地球，银白月光照亮绿植，写实摄影，细腻光影，画面简洁。"),
            Self(id: "watercolor", title: "水彩风景",
                 prompt: "山间湖泊与薄雾，清晨柔和的光线，水彩插画，纸张纹理，青绿色调，留出宽阔天空。"),
            Self(id: "wallpaper", title: "极简壁纸",
                 prompt: "深黑背景上的一弯银色新月，细腻月面质感，低饱和蓝色辉光，大面积留白，适合手表屏幕的极简壁纸。")
        ]
        case .video: [
            Self(id: "forest", title: "森林运镜",
                 prompt: "清晨森林，阳光穿过薄雾与树梢，镜头缓慢向前推进，树叶轻轻摆动，写实电影质感，平稳连续的镜头。"),
            Self(id: "ocean", title: "日落海面",
                 prompt: "日落时分的海面，金色光线铺在细小波纹上，镜头贴近水面缓慢平移，远处帆船轻轻驶过，温暖写实的电影画面。"),
            Self(id: "clouds", title: "云海延时",
                 prompt: "高山之上的云海延时摄影，云层沿山谷缓缓流动，天边从深蓝变为橙红，固定机位，平滑自然的光线变化。")
        ]
        }
    }
}

struct MediaRecord: Codable, Identifiable, Equatable {
    enum Phase: String, Codable {
        case submitting, queued, rendering, downloading, ready, failed, interrupted, paused
        var title: String {
            switch self {
            case .submitting: "正在提交"
            case .queued: "排队中"
            case .rendering: "正在生成"
            case .downloading: "正在保存"
            case .ready: "已保存到手表"
            case .failed: "生成失败"
            case .interrupted: "提交结果待确认"
            case .paused: "刷新已暂停"
            }
        }
    }

    let id: UUID
    let kind: MediaKind
    let prompt: String
    let model: String
    let size: String
    let quality: String?
    let seconds: String?
    let source: String
    let createdAt: Date
    var phase = Phase.submitting
    var jobID: String?
    var progress: Int?
    var error: String?
    private var favorite: Bool?

    var isFavorite: Bool {
        get { favorite ?? false }
        set { favorite = newValue }
    }

    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            prompt.localizedStandardContains(String(term)) || model.localizedStandardContains(String(term))
        }
    }

    init(kind: MediaKind, prompt: String, options: MediaOptions, source: String) {
        id = UUID()
        self.kind = kind
        self.prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        model = (kind == .image ? options.imageModel : options.videoModel)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        size = kind == .image ? options.imageSize : options.videoSize
        quality = kind == .image ? options.imageQuality : nil
        seconds = kind == .video ? options.videoSeconds : nil
        self.source = source
        createdAt = Date()
    }
}

struct MediaRepository {
    let directory: URL
    private var historyURL: URL { directory.appendingPathComponent("history.json") }

    func load() throws -> [MediaRecord] {
        guard FileManager.default.fileExists(atPath: historyURL.path) else { return [] }
        return try JSONDecoder().decode([MediaRecord].self, from: Data(contentsOf: historyURL))
    }

    func save(_ records: [MediaRecord]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: historyURL, options: .atomic)
    }

    func assetURL(_ record: MediaRecord) -> URL {
        directory.appendingPathComponent(record.id.uuidString)
            .appendingPathExtension(record.kind == .image ? "image" : "mp4")
    }

    func responseURL(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    func removeFiles(_ record: MediaRecord) throws {
        for url in [assetURL(record), responseURL(record.id)] {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }
}

enum MediaError: LocalizedError {
    case demoMode, emptyPrompt, invalidResult, invalidJob, differentSource, officialVideoUnavailable
    case busy, oversized, invalidImage, invalidVideo, server(String)

    var errorDescription: String? {
        switch self {
        case .demoMode: "请先在 ChatGPT 连接设置中关闭演示模式，并保存 API Key。"
        case .emptyPrompt: "请输入 1 至 32,000 字的画面描述。"
        case .invalidResult: "接口没有返回兼容的生成结果。"
        case .invalidJob: "接口返回的任务 ID 或状态不兼容。"
        case .differentSource: "请恢复创建此任务时的 ChatGPT API 地址，再刷新结果。"
        case .officialVideoUnavailable: "OpenAI Sora API 已于 2026 年 9 月 24 日停用。视频生成需要支持 /videos 协议的自定义接口。"
        case .busy: "请等待当前创作任务完成，再提交新任务。"
        case .oversized: "文件超出手表的接收上限，请降低尺寸或时长。"
        case .invalidImage: "返回的文件无法作为图片打开。"
        case .invalidVideo: "返回的文件不是兼容的 MP4 视频。"
        case .server(let message): String(message.prefix(240))
        }
    }
}
