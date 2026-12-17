import AppKit
import Foundation

/// 一次 GitHub Release 的信息
struct UpdateRelease {
    let version: String        // 例如 "1.2.0"（不带 v）
    let tag: String            // 例如 "v1.2.0"
    let notes: String
    let pageURL: URL
    let zipURL: URL?
    let sha256URL: URL?
}

enum UpdateCheckOutcome {
    case upToDate(latest: String)
    case available(UpdateRelease)
    case failure(String)
}

enum UpdateInstallError: LocalizedError {
    case alreadyUpdating
    case notWritable(String)
    case downloadFailed(String)
    case checksumMismatch
    case unzipFailed(String)
    case invalidBundle(String)

    var errorDescription: String? {
        switch self {
        case .alreadyUpdating:
            return "正在更新中，请稍候"
        case .notWritable(let path):
            return "没有写入权限，无法自动替换 \(path)"
        case .downloadFailed(let message):
            return "下载失败：\(message)"
        case .checksumMismatch:
            return "安装包校验失败（SHA-256 不匹配）"
        case .unzipFailed(let message):
            return "解压失败：\(message)"
        case .invalidBundle(let message):
            return "更新包内容异常：\(message)"
        }
    }
}

/// 检查 GitHub Releases 是否有新版本，并下载安装包完成自更新。
/// 只访问 GitHub 的公开接口，不携带任何用户数据。
final class UpdateChecker {
    static let shared = UpdateChecker()

    static let repo = "chao2949717794-arch/AudioGuard"

    private let apiLatest = URL(string: "https://api.github.com/repos/\(UpdateChecker.repo)/releases/latest")!
    private let releasesLatest = URL(string: "https://github.com/\(UpdateChecker.repo)/releases/latest")!
    let releasesPageURL = URL(string: "https://github.com/\(UpdateChecker.repo)/releases/latest")!

    private let queue = DispatchQueue(label: "local.audioguard.update")
    private(set) var isUpdating = false
    private var isChecking = false

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    private var debugEnabled: Bool {
        ProcessInfo.processInfo.environment["AUDIOGUARD_DEBUG"] != nil
            || FileManager.default.fileExists(atPath: "/tmp/audioguard_debug_on")
    }

    func log(_ message: String) {
        guard debugEnabled else { return }
        let url = URL(fileURLWithPath: "/tmp/audioguard_update.log")
        let line = "[Update] " + message + "\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - 版本号比较

    static func normalizedParts(_ version: String) -> [Int] {
        version.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            .split(separator: ".")
            .map { part -> Int in
                let digits = part.prefix(while: { $0.isNumber })
                return Int(digits) ?? 0
            }
    }

    static func isNewer(_ remote: String, than local: String) -> Bool {
        let a = normalizedParts(remote)
        let b = normalizedParts(local)
        let n = max(a.count, b.count)
        for i in 0..<n {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func versionString(fromTag tag: String) -> String {
        tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
    }

    // MARK: - 检查更新

    func check(force: Bool = false, completion: @escaping (UpdateCheckOutcome) -> Void) {
        if isChecking && !force {
            completion(.failure("正在检查更新，请稍候"))
            return
        }
        isChecking = true
        log("checking current=\(currentVersion)")

        var request = URLRequest(url: apiLatest, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AudioGuard/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            let finish: (UpdateCheckOutcome) -> Void = { outcome in
                self.isChecking = false
                self.log("check result: \(outcome)")
                DispatchQueue.main.async { completion(outcome) }
            }

            if let error = error {
                finish(.failure("网络请求失败：\(error.localizedDescription)"))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                finish(.failure("服务器无响应"))
                return
            }
            if http.statusCode == 404 {
                // 仓库还没有任何 Release
                finish(.upToDate(latest: self.currentVersion))
                return
            }
            if http.statusCode == 403 || http.statusCode == 429 {
                // GitHub API 匿名访问被限流 → 改用网页跳转兜底拿版本号
                self.isChecking = false
                self.checkViaRedirect(completion: completion)
                return
            }
            guard http.statusCode == 200, let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else {
                finish(.failure("解析更新信息失败（HTTP \(http.statusCode)）"))
                return
            }

            let version = Self.versionString(fromTag: tag)
            let assets = json["assets"] as? [[String: Any]] ?? []
            let zipURL = assets.first(where: { ($0["name"] as? String) == "AudioGuard-macOS.zip" })?["browser_download_url"] as? String
            let shaURL = assets.first(where: { ($0["name"] as? String) == "AudioGuard-macOS.zip.sha256" })?["browser_download_url"] as? String
            let pageURL = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? self.releasesLatest

            let release = UpdateRelease(version: version,
                                        tag: tag,
                                        notes: (json["body"] as? String) ?? "",
                                        pageURL: pageURL,
                                        zipURL: zipURL.flatMap(URL.init(string:)),
                                        sha256URL: shaURL.flatMap(URL.init(string:)))
            if Self.isNewer(version, than: self.currentVersion) {
                finish(.available(release))
            } else {
                finish(.upToDate(latest: version))
            }
        }.resume()
    }

    /// 备用通道：不跟随 /releases/latest 的 302 跳转，直接从 Location 里取 tag 名
    private final class RedirectCatcher: NSObject, URLSessionTaskDelegate {
        var finalURL: URL?

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            finalURL = request.url
            completionHandler(nil)
        }
    }

    private func checkViaRedirect(completion: @escaping (UpdateCheckOutcome) -> Void) {
        log("api rate limited, fallback to redirect")
        let catcher = RedirectCatcher()
        let session = URLSession(configuration: .ephemeral, delegate: catcher, delegateQueue: nil)
        var request = URLRequest(url: releasesLatest, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        request.setValue("AudioGuard/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: request) { [weak self] _, _, error in
            guard let self = self else { return }
            session.finishTasksAndInvalidate()

            guard let url = catcher.finalURL,
                  let tag = url.pathComponents.last,
                  tag.lowercased().hasPrefix("v") else {
                self.log("redirect fallback failed: \(error?.localizedDescription ?? "no redirect")")
                DispatchQueue.main.async { completion(.failure("检查更新失败，请检查网络后重试")) }
                return
            }
            let version = Self.versionString(fromTag: tag)
            let zip = URL(string: "https://github.com/\(Self.repo)/releases/download/\(tag)/AudioGuard-macOS.zip")
            let sha = URL(string: "https://github.com/\(Self.repo)/releases/download/\(tag)/AudioGuard-macOS.zip.sha256")
            let release = UpdateRelease(version: version, tag: tag, notes: "", pageURL: url, zipURL: zip, sha256URL: sha)
            let outcome: UpdateCheckOutcome = Self.isNewer(version, than: self.currentVersion)
                ? .available(release)
                : .upToDate(latest: version)
            self.log("redirect fallback result: \(outcome)")
            DispatchQueue.main.async { completion(outcome) }
        }.resume()
    }

    // MARK: - 下载并安装更新

    /// 下载新版本、校验 SHA-256、解压并把替换/重启交给后台脚本。
    /// 成功后调用方应在短暂延时后退出本进程（脚本会等旧进程退出后替换 App 并重新打开）。
    func downloadAndInstall(_ release: UpdateRelease, completion: @escaping (Result<Void, UpdateInstallError>) -> Void) {
        guard !isUpdating else {
            completion(.failure(.alreadyUpdating))
            return
        }
        guard let zipURL = release.zipURL else {
            completion(.failure(.invalidBundle("发布包中缺少 AudioGuard-macOS.zip")))
            return
        }
        let destURL = Bundle.main.bundleURL.standardizedFileURL
        let parent = destURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            completion(.failure(.notWritable(parent.path)))
            return
        }

        isUpdating = true
        log("start update \(currentVersion) -> \(release.version) dest=\(destURL.path)")

        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                try self.performInstall(release: release, zipURL: zipURL, destURL: destURL)
                DispatchQueue.main.async {
                    self.isUpdating = false
                    completion(.success(()))
                }
            } catch {
                let err = (error as? UpdateInstallError) ?? .downloadFailed(error.localizedDescription)
                self.log("install failed: \(err.localizedDescription)")
                DispatchQueue.main.async {
                    self.isUpdating = false
                    completion(.failure(err))
                }
            }
        }
    }

    private func performInstall(release: UpdateRelease, zipURL: URL, destURL: URL) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("AudioGuardUpdate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        // 1) 下载 zip
        let zipFile = work.appendingPathComponent("AudioGuard-macOS.zip")
        try downloadFile(from: zipURL, to: zipFile, label: "安装包")
        log("downloaded zip bytes=\((try? fm.attributesOfItem(atPath: zipFile.path)[.size] as? Int) ?? 0)")

        // 2) 校验 SHA-256（发布页附带 .sha256 时）
        if let shaURL = release.sha256URL, let expectedText = try? downloadString(from: shaURL) {
            let token = expectedText.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
            if token.count >= 64 {
                let actual = try sha256(of: zipFile)
                log("sha256 expected=\(token.prefix(16))… actual=\(actual.prefix(16))…")
                guard actual.lowercased() == token.lowercased() else {
                    throw UpdateInstallError.checksumMismatch
                }
            }
        }

        // 3) 解压
        let extractDir = work.appendingPathComponent("extract", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        do {
            _ = try runProcess("/usr/bin/ditto", ["-x", "-k", zipFile.path, extractDir.path])
        } catch {
            throw UpdateInstallError.unzipFailed(error.localizedDescription)
        }

        // 4) 校验解压出来的 App
        let items = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
        guard let newApp = items.first(where: { $0.pathExtension == "app" }) else {
            throw UpdateInstallError.invalidBundle("压缩包里没有 .app")
        }
        let plistURL = newApp.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plistURL) as? [String: Any],
              let newVersion = info["CFBundleShortVersionString"] as? String,
              let executable = info["CFBundleExecutable"] as? String else {
            throw UpdateInstallError.invalidBundle("Info.plist 缺失或损坏")
        }
        let execURL = newApp.appendingPathComponent("Contents/MacOS/\(executable)")
        guard fm.isExecutableFile(atPath: execURL.path) else {
            throw UpdateInstallError.invalidBundle("可执行文件缺失")
        }
        guard Self.isNewer(newVersion, than: currentVersion) || newVersion == release.version else {
            throw UpdateInstallError.invalidBundle("版本号不符（\(newVersion)）")
        }
        log("extracted app=\(newApp.lastPathComponent) version=\(newVersion)")
        _ = try? runProcess("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])

        // 5) 把新 App 暂存到目标目录（隐藏文件名），等旧进程退出后由脚本原子替换
        let parent = destURL.deletingLastPathComponent()
        let staged = parent.appendingPathComponent(".audioguard-new-\(UUID().uuidString).app")
        let backup = parent.appendingPathComponent(".audioguard-old-\(UUID().uuidString).app")
        try? fm.removeItem(at: staged)
        _ = try runProcess("/usr/bin/ditto", [newApp.path, staged.path])
        _ = try? runProcess("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", staged.path])

        // 6) 写替换脚本并后台启动
        let logPath = debugEnabled ? "/tmp/audioguard_install.log" : "/dev/null"
        let script = """
        #!/bin/sh
        PID="$1"; STAGED="$2"; DEST="$3"; BACKUP="$4"; LOG="$5"
        exec >>"$LOG" 2>&1
        echo "installer start pid=$PID"
        i=0
        while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 150 ]; do sleep 0.2; i=$((i+1)); done
        echo "old process exited after $i ticks"
        rm -rf "$BACKUP"
        if mv "$DEST" "$BACKUP"; then
          if mv "$STAGED" "$DEST"; then
            xattr -dr com.apple.quarantine "$DEST" 2>/dev/null
            rm -rf "$BACKUP"
            echo "replaced ok, reopening"
            open "$DEST"
          else
            echo "replace failed, restoring backup"
            rm -rf "$STAGED"
            mv "$BACKUP" "$DEST"
          fi
        else
          echo "backup move failed"
          rm -rf "$STAGED"
        fi
        """
        let scriptURL = fm.temporaryDirectory.appendingPathComponent("audioguard-install-\(UUID().uuidString).sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [scriptURL.path,
                          String(ProcessInfo.processInfo.processIdentifier),
                          staged.path, destURL.path, backup.path, logPath]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        log("installer spawned pid=\(proc.processIdentifier) staged=\(staged.lastPathComponent)")
    }

    // MARK: - 工具方法

    private func downloadFile(from url: URL, to dest: URL, label: String) throws {
        let sem = DispatchSemaphore(value: 0)
        var failure: String?
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 120)
        request.setValue("AudioGuard/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let task = URLSession.shared.downloadTask(with: request) { tmp, response, error in
            defer { sem.signal() }
            if let error = error {
                failure = error.localizedDescription
                return
            }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, let tmp = tmp else {
                failure = "服务器返回 \((response as? HTTPURLResponse)?.statusCode ?? -1)"
                return
            }
            do {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
            } catch {
                failure = error.localizedDescription
            }
        }
        task.resume()
        if sem.wait(timeout: .now() + 180) == .timedOut {
            task.cancel()
            throw UpdateInstallError.downloadFailed("\(label)下载超时")
        }
        if let failure = failure {
            throw UpdateInstallError.downloadFailed("\(label)：\(failure)")
        }
    }

    private func downloadString(from url: URL) throws -> String {
        let sem = DispatchSemaphore(value: 0)
        var result: String?
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
        request.setValue("AudioGuard/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let task = URLSession.shared.dataTask(with: request) { data, response, _ in
            defer { sem.signal() }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data = data else { return }
            result = String(data: data, encoding: .utf8)
        }
        task.resume()
        if sem.wait(timeout: .now() + 30) == .timedOut {
            task.cancel()
            throw UpdateInstallError.downloadFailed("校验文件下载超时")
        }
        guard let text = result else {
            throw UpdateInstallError.downloadFailed("校验文件下载失败")
        }
        return text
    }

    private func sha256(of file: URL) throws -> String {
        let output = try runProcess("/usr/bin/shasum", ["-a", "256", file.path])
        return output.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
    }

    @discardableResult
    private func runProcess(_ path: String, _ arguments: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        try p.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let outStr = String(data: outData, encoding: .utf8) ?? ""
        let errStr = String(data: errData, encoding: .utf8) ?? ""
        guard p.terminationStatus == 0 else {
            let name = URL(fileURLWithPath: path).lastPathComponent
            let detail = (errStr.isEmpty ? outStr : errStr).trimmingCharacters(in: .whitespacesAndNewlines)
            throw UpdateInstallError.downloadFailed("\(name) 失败：\(detail)")
        }
        return outStr + errStr
    }
}
