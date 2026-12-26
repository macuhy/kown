import Foundation

/// 文档预切块(大文档分块入库时携带页码 + 来源元数据)。
/// `page` 是该块所属的 1-based 页码(PDF / PPTX / XLSX / EPUB 才有;纯文本 / 网页为 nil)。
/// 老存档没有 `chunks`,检索时回退到对 `KnowledgeDoc.text` 现场切块(见 LocalRAG)。
struct DocChunk: Codable, Hashable, Sendable {
    var text: String
    /// 1-based 页码,nil 表示无分页概念(txt/md/网页)。
    var page: Int?

    init(text: String, page: Int? = nil) {
        self.text = text
        self.page = page
    }
}

/// 知识库里的一份文档(抽取后的纯文本快照)。
///
/// 大文档(整本 PDF / Office / EPUB / 活目录增量同步)入库时会预切块到 `chunks`,
/// 每块带页码 + 来源文件名;Obsidian / Markdown 文档还会保留 `[[双链]]` 与 YAML frontmatter 标签。
/// **Codable 向后兼容**:新增字段均为 optional,老存档解码出来为 nil,完全不破坏既有 `folders.json`。
struct KnowledgeDoc: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var text: String
    var addedAt: Date
    /// 预切块(带页码)。nil = 老文档,检索时现场切 `text`。
    var chunks: [DocChunk]?
    /// 来源文件名(文件夹批量导入时,`name` 可能带相对路径,这里保留纯文件名)。
    var sourceFile: String?
    /// 文档总页数(PDF / PPTX / XLSX / EPUB 才有,展示用)。
    var pageCount: Int?
    /// 活目录绑定时的相对路径(增量同步匹配与删除清理用)。
    var relativePath: String?
    /// 磁盘源文件最后修改时间(增量比对 mtime 用)。
    var sourceModifiedAt: Date?
    /// 源文件稳定内容哈希(mtime 变动但内容未改时避免重复切块与重算向量)。
    var contentHash: String?
    /// 提取自 Markdown/Obsidian 的 `[[双链]]` 目标列表。
    var wikiLinks: [String]?
    /// 提取自 YAML frontmatter 的标签列表(融入知识图谱实体枢纽)。
    var frontmatterTags: [String]?

    init(
        id: UUID = UUID(),
        name: String,
        text: String,
        addedAt: Date = Date(),
        chunks: [DocChunk]? = nil,
        sourceFile: String? = nil,
        pageCount: Int? = nil,
        relativePath: String? = nil,
        sourceModifiedAt: Date? = nil,
        contentHash: String? = nil,
        wikiLinks: [String]? = nil,
        frontmatterTags: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.text = text
        self.addedAt = addedAt
        self.chunks = chunks
        self.sourceFile = sourceFile
        self.pageCount = pageCount
        self.relativePath = relativePath
        self.sourceModifiedAt = sourceModifiedAt
        self.contentHash = contentHash
        self.wikiLinks = wikiLinks
        self.frontmatterTags = frontmatterTags
    }

    // 兼容旧 JSON:缺新字段时以 decodeIfPresent 解出 nil。
    enum CodingKeys: String, CodingKey {
        case id, name, text, addedAt, chunks, sourceFile, pageCount
        case relativePath, sourceModifiedAt, contentHash, wikiLinks, frontmatterTags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.text = try c.decode(String.self, forKey: .text)
        self.addedAt = try c.decode(Date.self, forKey: .addedAt)
        self.chunks = try c.decodeIfPresent([DocChunk].self, forKey: .chunks)
        self.sourceFile = try c.decodeIfPresent(String.self, forKey: .sourceFile)
        self.pageCount = try c.decodeIfPresent(Int.self, forKey: .pageCount)
        self.relativePath = try c.decodeIfPresent(String.self, forKey: .relativePath)
        self.sourceModifiedAt = try c.decodeIfPresent(Date.self, forKey: .sourceModifiedAt)
        self.contentHash = try c.decodeIfPresent(String.self, forKey: .contentHash)
        self.wikiLinks = try c.decodeIfPresent([String].self, forKey: .wikiLinks)
        self.frontmatterTags = try c.decodeIfPresent([String].self, forKey: .frontmatterTags)
    }

    var charCount: Int { text.count }
}

/// 一个会话级「资料夹」:若干文档常驻,发送时按问题本地检索 top-K 片段注入上下文。
/// 可选绑定一个本地活目录(含 Obsidian Vault),按文件 mtime/哈希增量同步变更文档。
struct KnowledgeFolder: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var docs: [KnowledgeDoc]
    var createdAt: Date
    var updatedAt: Date
    /// 绑定的本地活目录路径(如 Obsidian Vault 路径);nil 表示普通资料夹。
    var boundFolderPath: String?
    /// 沙盒安全作用域书签数据(跨重启重新打开本地目录用)。
    var boundFolderBookmark: Data?
    /// 最近一次活目录增量同步时间。
    var lastSyncedAt: Date?
    /// 是否自动监听本地目录变更并增量同步。
    var autoWatchEnabled: Bool
    /// 是否识别为 Obsidian Vault(存在 `.obsidian` 目录或文档含 `[[双链]]`)。
    var isObsidianVault: Bool

    init(
        id: UUID = UUID(),
        name: String,
        docs: [KnowledgeDoc] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        boundFolderPath: String? = nil,
        boundFolderBookmark: Data? = nil,
        lastSyncedAt: Date? = nil,
        autoWatchEnabled: Bool = false,
        isObsidianVault: Bool = false
    ) {
        self.id = id
        self.name = name
        self.docs = docs
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.boundFolderPath = boundFolderPath
        self.boundFolderBookmark = boundFolderBookmark
        self.lastSyncedAt = lastSyncedAt
        self.autoWatchEnabled = autoWatchEnabled
        self.isObsidianVault = isObsidianVault
    }

    enum CodingKeys: String, CodingKey {
        case id, name, docs, createdAt, updatedAt
        case boundFolderPath, boundFolderBookmark, lastSyncedAt, autoWatchEnabled, isObsidianVault
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.docs = try c.decodeIfPresent([KnowledgeDoc].self, forKey: .docs) ?? []
        self.createdAt = try c.decode(Date.self, forKey: .createdAt)
        self.updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        self.boundFolderPath = try c.decodeIfPresent(String.self, forKey: .boundFolderPath)
        self.boundFolderBookmark = try c.decodeIfPresent(Data.self, forKey: .boundFolderBookmark)
        self.lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        self.autoWatchEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoWatchEnabled) ?? false
        self.isObsidianVault = try c.decodeIfPresent(Bool.self, forKey: .isObsidianVault) ?? false
    }

    var totalChars: Int { docs.reduce(0) { $0 + $1.charCount } }
    var isLiveBound: Bool { boundFolderPath != nil && !(boundFolderPath?.isEmpty ?? true) }
}

/// 知识库持久化:全部资料夹存进 `syncedDataDir/knowledge/folders.json`(随 iCloud 同步)。
@MainActor
enum KnowledgeStore {
    private static var dir: URL {
        Platform.syncedDataDir.appendingPathComponent("knowledge", isDirectory: true)
    }
    private static var fileURL: URL {
        dir.appendingPathComponent("folders.json")
    }

    static func loadAll() -> [KnowledgeFolder] {
        guard let data = try? Data(contentsOf: fileURL),
              let folders = try? JSONDecoder().decode([KnowledgeFolder].self, from: data)
        else { return [] }
        return folders
    }

    static func saveAll(_ folders: [KnowledgeFolder]) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(folders) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
