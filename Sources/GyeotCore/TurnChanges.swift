import CryptoKit
import Foundation

public struct FileEdit: Codable, Sendable, Identifiable {
    public let path: String
    public let patch: String
    public let added: Int
    public let removed: Int
    public var id: String { path }

    static func eligible(_ path: String) -> Bool {
        let parts = path.lowercased().components(separatedBy: "/")
        guard let name = parts.last, !path.isEmpty, !path.contains(where: { $0.isNewline || $0 == "\t" }),
            !parts.contains(".."), !parts.contains(".git"), !parts.contains(".ssh"), !parts.contains(".aws"),
            !name.hasPrefix(".env"), !name.contains("credential"), !name.contains("secret"),
            !["auth.json", "id_rsa", "id_ed25519", ".netrc", ".npmrc"].contains(name)
        else { return false }
        return ![".key", ".pem", ".p12", ".pfx", ".der"].contains(where: name.hasSuffix)
    }

    static func parse(_ source: String) -> [FileEdit] {
        guard source.utf8.count <= 2_000_000 else { return [] }
        var files: [FileEdit] = []
        var patch = ""
        var path = ""
        var plus = 0
        var minus = 0
        var hunk = false
        func finish() {
            guard eligible(path), !patch.contains("PRIVATE KEY-----") else { return }
            let edit = FileEdit(path: path, patch: patch, added: plus, removed: minus)
            files.append(edit)
        }
        for raw in source.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            if line.hasPrefix("diff --git ") {
                finish()
                patch = ""
                path = line.components(separatedBy: " b/").dropFirst().joined(separator: " b/")
                plus = 0
                minus = 0
                hunk = false
            } else if !hunk && (line.hasPrefix("+++ ") || line.hasPrefix("--- ")) {
                var file = String(line.dropFirst(4).prefix { $0 != "\t" })
                if file.hasPrefix("b/") || file.hasPrefix("a/") { file.removeFirst(2) }
                if file != "/dev/null" { path = file }
            } else if line.hasPrefix("@@ ") {
                hunk = true
            } else if hunk && line.hasPrefix("+") {
                plus += 1
            } else if hunk && line.hasPrefix("-") {
                minus += 1
            }
            patch += line + "\n"
        }
        finish()
        return files
    }
}

public struct TurnChanges: Codable, Sendable {
    public private(set) var files: [FileEdit]
    public var canUndo = false
    public var undone = false
    public var folder: String?
    public var head: String?
    fileprivate var root: String?
    fileprivate var hashes: [String: String] = [:]
    fileprivate var overlay: String?
    public var incomplete = false

    public init(patch: String) {
        files = FileEdit.parse(patch)
        let headers = patch.split(separator: "\n").filter { $0.hasPrefix("diff --git ") }.count
        incomplete = !patch.isEmpty && files.count != max(1, headers)
    }
    public func including(provider: TurnChanges?) -> Self {
        var value = self
        if let provider {
            let extra = provider.files.filter { file in !files.contains { $0.path == file.path } }
            if !extra.isEmpty {
                value.files += extra
                value.canUndo = false
                value.incomplete = true
            }
        }
        return value
    }

    public func undo(in project: URL) throws {
        guard canUndo, !undone, let root, let folder,
            project.resolvingSymlinksInPath().path == folder
        else { throw ProjectError.changed }
        let git = Git(folder: URL(fileURLWithPath: root))
        guard try git.read(["rev-parse", "HEAD"]) == head, !files.isEmpty else { throw ProjectError.changed }
        for file in files {
            guard let hash = hashes[file.path], try git.fingerprint(file.path) == hash else {
                throw ProjectError.changed
            }
        }
        guard try git.read(["diff", "--cached", "--name-only", "--"] + files.map(\.path)).isEmpty else {
            throw ProjectError.changed
        }
        try git.apply(files.map(\.patch).joined(), reverse: true)
    }

    public func worktree(in project: URL) throws -> URL {
        let project = project.resolvingSymlinksInPath()
        let repo = try Git.project(project)
        let base = repo.folder
        guard let head, let overlay, root == base.path, folder == project.path,
            !incomplete, !head.isEmpty, head.allSatisfy(\.isHexDigit)
        else { throw ProjectError.unavailable }
        let name = "panel-" + String(UUID().uuidString.prefix(10)).lowercased()
        let dest = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/worktrees")
            .appendingPathComponent(name).appendingPathComponent(base.lastPathComponent)
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try repo.read(["worktree", "add", "--detach", dest.path, head])
        if !overlay.isEmpty {
            do { try Git(folder: dest).apply(overlay) } catch {
                // --check가 거절한 깨끗한 새 작업 트리만 정리합니다.
                _ = try? repo.read(["worktree", "remove", dest.path])
                throw ProjectError.unavailable
            }
        }
        if project.path == base.path { return dest }
        return dest.appendingPathComponent(String(project.path.dropFirst(base.path.count + 1)))
    }

    public static func currentHead(in project: URL) throws -> TurnChanges {
        let project = project.resolvingSymlinksInPath()
        let repo = try Git.project(project)
        var value = TurnChanges(patch: "")
        value.folder = project.path
        value.root = repo.folder.path
        value.head = try repo.read(["rev-parse", "--verify", "HEAD"])
        value.overlay = ""
        return value
    }
}

enum ProjectError: LocalizedError {
    case unavailable, changed
    var errorDescription: String? {
        switch self {
        case .unavailable: "저장한 변경을 적용할 수 없습니다. Git 저장소와 커밋, 폴더 권한을 확인해 주세요."
        case .changed: "작업 후 파일이나 저장소가 달라져 취소하지 않았습니다."
        }
    }
}

private struct Git {
    let folder: URL
    var environment: [String: String] = [:]
    static func project(_ folder: URL) throws -> Git {
        let directory = try Git(folder: folder).read(["rev-parse", "--show-toplevel"])
        let root = URL(fileURLWithPath: directory).resolvingSymlinksInPath().path
        guard folder.path == root || folder.path.hasPrefix(root + "/") else { throw ProjectError.unavailable }
        return Git(folder: URL(fileURLWithPath: root))
    }

    func read(_ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.currentDirectoryURL = folder
        p.arguments =
            [
                "--no-pager", "--literal-pathspecs", "-c", "core.hooksPath=/dev/null",
                "-c", "core.fsmonitor=false", "-c", "core.quotePath=false",
            ] + args
        p.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "GIT_OPTIONAL_LOCKS": "0",
            "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1",
        ].merging(environment) { _, new in new }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardInput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        var data = Data()
        while let part = try pipe.fileHandleForReading.read(upToCount: 65536), !part.isEmpty {
            data.append(part)
            if data.count > 2_000_000 {
                pipe.fileHandleForReading.closeFile()
                if p.isRunning { p.terminate() }
                throw ProjectError.unavailable
            }
        }
        p.waitUntilExit()
        guard p.terminationStatus == 0, var s = String(data: data, encoding: .utf8) else {
            throw ProjectError.unavailable
        }
        if s.last == "\n" { s.removeLast() }
        return s
    }
    func fingerprint(_ path: String) throws -> String {
        let url = folder.appendingPathComponent(path)
        guard !path.hasPrefix("/"), FileEdit.eligible(path),
            url.resolvingSymlinksInPath().path == url.path
        else { throw ProjectError.unavailable }
        guard FileManager.default.fileExists(atPath: url.path) else { return "missing" }
        let a = try FileManager.default.attributesOfItem(atPath: url.path)
        guard a[.type] as? FileAttributeType == .typeRegular, (a[.size] as? Int ?? .max) < 2_000_000 else {
            throw ProjectError.unavailable
        }
        return SHA256.hash(data: try Data(contentsOf: url)).description
    }
    func apply(_ patch: String, reverse: Bool = false) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(patch.utf8).write(to: url, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: url) }
        let args = ["apply", "--whitespace=nowarn"] + (reverse ? ["--reverse"] : [])
        _ = try read(args + ["--check", url.path])
        _ = try read(args + [url.path])
    }
}

// 실제 Git 인덱스와 오브젝트 저장소를 건드리지 않고 같은 폴더의 작업 전후를 비교합니다.
public final class ProjectCapture {
    private let project: URL
    private let git: Git
    private let temporary: URL
    private var scope: String {
        project.path == git.folder.path ? "." : String(project.path.dropFirst(git.folder.path.count + 1))
    }
    private var before = ""
    private var incomplete = false

    public init(folder: URL) throws {
        project = folder.resolvingSymlinksInPath()
        var g = try Git.project(project)
        let objects = try g.read(["rev-parse", "--path-format=absolute", "--git-path", "objects"])
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let local = temporary.appendingPathComponent("objects")
        try FileManager.default.createDirectory(
            at: local, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        g.environment = [
            "GIT_INDEX_FILE": temporary.appendingPathComponent("index").path,
            "GIT_OBJECT_DIRECTORY": local.path, "GIT_ALTERNATE_OBJECT_DIRECTORIES": objects,
        ]
        git = g
        before = try tree()
    }
    deinit { try? FileManager.default.removeItem(at: temporary) }

    private func tree() throws -> String {
        _ = try git.read(["read-tree", "HEAD"])
        let status = try git.read([
            "status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all", "--", scope,
        ])
        let paths = status.split(separator: "\0").map { String($0.dropFirst(3)) }
        guard paths.count <= 500 else { throw ProjectError.unavailable }
        var selected: [String] = []
        for path in paths {
            guard FileEdit.eligible(path) else { continue }
            guard (try? git.fingerprint(path)) != nil else {
                incomplete = true
                continue
            }
            selected.append(path)
        }
        if !selected.isEmpty { _ = try git.read(["add", "--"] + selected) }
        return try git.read(["write-tree"])
    }
    public func finish(previousPaths: Set<String> = []) throws -> TurnChanges {
        let after = try tree()
        let args = [
            "diff", "--no-renames", "--no-ext-diff", "--no-textconv", "--no-color", "--src-prefix=a/",
            "--dst-prefix=b/",
        ]
        let patch = try git.read(args + [before, after, "--", scope])
        var value = TurnChanges(patch: patch)
        let head = try git.read(["rev-parse", "HEAD"])
        value.root = git.folder.path
        value.folder = project.path
        value.head = head
        // 이 대화가 다룬 파일만 가져갑니다. 별도로 수정해 둔 다른 파일은 복사하지 않습니다.
        let paths = previousPaths.union(value.files.map(\.path)).filter(FileEdit.eligible).sorted()
        let overlay = paths.isEmpty ? "" : try git.read(args + [head, after, "--"] + paths)
        let extra = TurnChanges(patch: overlay)
        value.incomplete = incomplete || value.incomplete || extra.incomplete || overlay.contains("Binary files ")
        if !value.incomplete { value.overlay = overlay.isEmpty ? "" : overlay + "\n" }
        for edit in value.files {
            value.hashes[edit.path] = try git.fingerprint(edit.path)
        }
        let plain = Git(folder: git.folder)
        let staged = paths.isEmpty ? "" : try plain.read(["diff", "--cached", "--name-only", "--"] + paths)
        value.canUndo = !value.files.isEmpty && !value.incomplete && staged.isEmpty && !patch.contains("Binary files ")
        return value
    }
}
