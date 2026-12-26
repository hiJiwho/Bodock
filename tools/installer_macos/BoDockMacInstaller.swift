import Cocoa
import WebKit

private let kTrustedHost = "boardest-windows-installer.web.app"
private let kTrustedInstallerURL = "https://boardest-windows-installer.web.app/bodock"
private let kCustomUserAgentTag = "bodock-mac-install"
private let kScriptHandlerName = "bodockInstaller"
private let kLaunchAgentLabel = "com.hijiwho.bodock.autostart"
private let kProductVersion = "1.0.0"

// =============================================================================
// Download Delegate with Real-Time Progress Streaming
// =============================================================================
final class PackageDownloader: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession!
    private let destinationURL: URL
    private let onProgress: (Int, Int64, Int64) -> Void
    private let onComplete: (Result<URL, Error>) -> Void
    private var lastReportedPercent: Int = -1
    private var lastReportTime: Date = .distantPast
    private var finished = false

    init(
        destinationURL: URL,
        onProgress: @escaping (Int, Int64, Int64) -> Void,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
        self.onComplete = onComplete
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func start(url: URL) {
        var request = URLRequest(url: url)
        request.setValue("BoDockMacInstaller/\(kProductVersion)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        task.resume()
    }

    func cancel() {
        session.invalidateAndCancel()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let percent: Int
        if totalBytesExpectedToWrite > 0 {
            percent = Int(min(100, (totalBytesWritten * 100) / totalBytesExpectedToWrite))
        } else {
            percent = 0
        }

        let now = Date()
        if percent != lastReportedPercent || now.timeIntervalSince(lastReportTime) >= 0.18 {
            lastReportedPercent = percent
            lastReportTime = now
            onProgress(percent, totalBytesWritten, max(0, totalBytesExpectedToWrite))
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let httpResp = downloadTask.response as? HTTPURLResponse, !(200...299).contains(httpResp.statusCode) {
            finish(.failure(NSError(
                domain: "BoDockInstaller",
                code: httpResp.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "서버 응답 오류 (HTTP \(httpResp.statusCode))"]
            )))
            return
        }

        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            onProgress(100, 0, 0)
            finish(.success(destinationURL))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            finish(.failure(error))
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        guard !finished else { return }
        finished = true
        session.finishTasksAndInvalidate()
        onComplete(result)
    }
}

// =============================================================================
// Main macOS Installer Window & WebKit Bridge
// =============================================================================
final class InstallerController: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    private var window: NSWindow!
    private var webView: WKWebView!
    private var activeDownloader: PackageDownloader?

    private let tempWorkDir: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("BoDockMacInstaller_\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)

    private var isBusy = false
    private var installedAppPath = "/Applications/Bo-dock.app"
    private var defaultVariant = "launcher"

    func applicationDidFinishLaunching(_ notification: Notification) {
        parseCommandLineArgs()
        setupWindowAndWebView()
        navigateToOnlineInstaller()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        activeDownloader?.cancel()
        try? FileManager.default.removeItem(at: tempWorkDir)
    }

    private func parseCommandLineArgs() {
        for arg in CommandLine.arguments.dropFirst() {
            let lower = arg.lowercased()
            if lower == "--tools" { defaultVariant = "tools" }
            if lower == "--launcher" { defaultVariant = "launcher" }
        }
    }

    private func setupWindowAndWebView() {
        let contentRect = NSRect(x: 0, y: 0, width: 760, height: 585)
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]

        window = NSWindow(contentRect: contentRect, styleMask: styleMask, backing: .buffered, defer: false)
        window.title = "Bodock 온라인 설치 마법사"
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(calibratedRed: 11.0 / 255.0, green: 12.0 / 255.0, blue: 16.0 / 255.0, alpha: 1.0)
        window.appearance = NSAppearance(named: .darkAqua)
        window.delegate = self
        window.center()

        let config = WKWebViewConfiguration()
        config.applicationNameForUserAgent = kCustomUserAgentTag
        config.userContentController.add(self, name: kScriptHandlerName)
        config.websiteDataStore = .nonPersistent()

        webView = WKWebView(frame: contentRect, configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")

        window.contentView = webView
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isBusy {
            let alert = NSAlert()
            alert.messageText = "설치가 진행 중입니다"
            alert.informativeText = "설치 작업을 중단하고 창을 닫으시겠습니까?"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "계속 설치")
            alert.addButton(withTitle: "중단하고 닫기")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                return false
            }
            activeDownloader?.cancel()
            isBusy = false
        }
        return true
    }

    // MARK: - Origin Security Checks
    private func isTrustedURL(_ url: URL?) -> Bool {
        guard let url = url else { return false }
        return url.scheme?.lowercased() == "https" && url.host?.lowercased() == kTrustedHost
    }

    private func isAllowedDownloadURL(_ url: URL, isRedirect: Bool = false) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              (url.port == nil || url.port == 443),
              let host = url.host?.lowercased() else {
            return false
        }
        let pathLow = url.path.lowercased()
        if host == "github.com" && (
            pathLow.hasPrefix("/hijiwho/bodock/") ||
            pathLow.hasPrefix("/hijiwho/bodock-releases/") ||
            pathLow.hasPrefix("/hijiwho/bodock-store/")
        ) {
            return true
        }
        if host == kTrustedHost {
            return true
        }
        if isRedirect && (host == "objects.githubusercontent.com" || host == "release-assets.githubusercontent.com") {
            return true
        }
        return false
    }

    private func navigateToOnlineInstaller() {
        let ts = Int(Date().timeIntervalSince1970)
        let urlStr = "\(kTrustedInstallerURL)?mode=install&variant=\(defaultVariant)&ver=\(kProductVersion)&t=\(ts)"
        if let url = URL(string: urlStr) {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 25)
            req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            webView.load(req)
        }
    }

    private func showOfflineFallback(message: String? = nil) {
        let desc = (message ?? "인터넷에 연결할 수 없습니다. 네트워크 상태를 확인한 후 [다시 시도]를 눌러주세요.")
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")

        let html = """
        <!DOCTYPE html>
        <html lang="ko">
        <head>
          <meta charset="UTF-8">
          <title>네트워크 연결 필요 - Bodock</title>
          <style>
            * { margin: 0; padding: 0; box-sizing: border-box; user-select: none; font-family: -apple-system, BlinkMacSystemFont, sans-serif; }
            body { background: #0B0C10; color: #FFFFFE; width: 100vw; height: 100vh; display: flex; align-items: center; justify-content: center; }
            .card { background: #16161A; border: 1.5px solid rgba(239,69,101,0.4); border-radius: 16px; padding: 32px 28px; width: 520px; max-width: 90vw; text-align: center; box-shadow: 0 12px 40px rgba(0,0,0,0.6); }
            .icon { font-size: 44px; margin-bottom: 12px; }
            h2 { font-size: 19px; font-weight: 800; color: #fff; margin-bottom: 10px; }
            p { font-size: 12.5px; color: rgba(255,255,255,0.72); line-height: 1.55; margin-bottom: 24px; }
            .btn-row { display: flex; justify-content: center; gap: 10px; }
            .btn { padding: 10px 20px; border-radius: 9px; font-size: 13px; font-weight: 700; border: none; cursor: pointer; }
            .btn-primary { background: linear-gradient(135deg, #00F5D4, #00C9AD); color: #0B0C10; }
            .btn-secondary { background: rgba(255,255,255,0.08); color: #fff; border: 1px solid rgba(255,255,255,0.14); }
          </style>
        </head>
        <body>
          <div class="card">
            <div class="icon">📡</div>
            <h2>인터넷 연결이 필요합니다</h2>
            <p>\(desc)</p>
            <div class="btn-row">
              <button class="btn btn-secondary" onclick="window.webkit.messageHandlers.bodockInstaller.postMessage({action:'close'})">닫기</button>
              <button class="btn btn-primary" onclick="window.webkit.messageHandlers.bodockInstaller.postMessage({action:'retry'})">다시 시도 ↻</button>
            </div>
          </div>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    // MARK: - WKNavigationDelegate
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if url.absoluteString == "about:blank" || isTrustedURL(url) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsErr = error as NSError
        if nsErr.code == NSURLErrorCancelled { return }
        showOfflineFallback(message: "설치 페이지를 불러오지 못했습니다: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsErr = error as NSError
        if nsErr.code == NSURLErrorCancelled { return }
        showOfflineFallback(message: "페이지 로드 오류: \(error.localizedDescription)")
    }

    // MARK: - JS Bridge Messaging
    private func sendToWeb(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: []),
              let jsonStr = String(data: data, encoding: .utf8) else {
            return
        }
        let js = "window.__onHostMessage && window.__onHostMessage(\(jsonStr));"
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    private func sendOk(reqId: String, extra: [String: Any] = [:]) {
        var payload: [String: Any] = ["reqId": reqId, "ok": true]
        for (k, v) in extra { payload[k] = v }
        sendToWeb(payload)
    }

    private func sendError(reqId: String, message: String) {
        DispatchQueue.main.async { [weak self] in self?.isBusy = false }
        sendToWeb(["reqId": reqId, "ok": false, "error": message])
    }

    // MARK: - WKScriptMessageHandler
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == kScriptHandlerName else { return }

        // Origin validation: only https://boardest-windows-installer.web.app or about:blank offline page
        let origin = message.frameInfo.securityOrigin
        let isTrustedOrigin = (origin.protocol.lowercased() == "https" && origin.host.lowercased() == kTrustedHost)
        let isOfflinePage = (origin.protocol.isEmpty && origin.host.isEmpty)
        guard isTrustedOrigin || isOfflinePage else { return }

        var bodyDict: [String: Any]?
        if let dict = message.body as? [String: Any] {
            bodyDict = dict
        } else if let str = message.body as? String,
                  let data = str.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            bodyDict = parsed
        }
        guard let payload = bodyDict, let action = payload["action"] as? String else { return }
        let reqId = payload["reqId"] as? String ?? ""

        // Offline page may only trigger retry or close
        if isOfflinePage && action != "retry" && action != "close" {
            return
        }

        switch action {
        case "uiReady":
            let targetDir = FileManager.default.isWritableFile(atPath: "/Applications")
                ? "/Applications/Bo-dock.app"
                : (NSHomeDirectory() + "/Applications/Bo-dock.app")
            sendToWeb([
                "type": "init",
                "platform": "macos",
                "mode": "install",
                "variant": defaultVariant,
                "installDir": targetDir,
                "appVersion": kProductVersion
            ])

        case "retry":
            navigateToOnlineInstaller()

        case "minimize":
            window.miniaturize(nil)

        case "close":
            if !isBusy {
                NSApp.terminate(nil)
            }

        case "killProcesses":
            isBusy = true
            DispatchQueue.global(qos: .userInitiated).async {
                self.handleKillProcesses(reqId: reqId)
            }

        case "downloadPackage":
            isBusy = true
            let urlStr = payload["url"] as? String ?? ""
            let fileName = payload["fileName"] as? String ?? "bodock-macos.zip"
            handleDownloadPackage(reqId: reqId, urlString: urlStr, fileName: fileName)

        case "extractAndCopyApp":
            isBusy = true
            let zipPath = payload["zipPath"] as? String ?? ""
            DispatchQueue.global(qos: .userInitiated).async {
                self.handleExtractAndCopyApp(reqId: reqId, zipPath: zipPath)
            }

        case "createShortcutsAndAutostart":
            let autostart = payload["autostart"] as? Bool ?? true
            let appPath = installedAppPath
            DispatchQueue.global(qos: .userInitiated).async {
                self.handleCreateShortcutsAndAutostart(reqId: reqId, appPath: appPath, autostart: autostart)
            }

        case "launchApp":
            let appPath = installedAppPath
            handleLaunchApp(appPath: appPath)

        default:
            break
        }
    }

    // MARK: - Stage 1: Kill running Bo-dock processes
    private func handleKillProcesses(reqId: String) {
        let targets = ["bo-dock", "bodock", "launcher3_app", "bodock_class"]
        let myPid = ProcessInfo.processInfo.processIdentifier

        for app in NSWorkspace.shared.runningApplications {
            if app.processIdentifier == myPid { continue }
            let name = (app.localizedName ?? "").lowercased()
            let bundle = (app.bundleIdentifier ?? "").lowercased()
            if targets.contains(where: { name.contains($0) || bundle.contains($0) }) {
                app.terminate()
                for _ in 0..<20 {
                    if app.isTerminated { break }
                    Thread.sleep(forTimeInterval: 0.1)
                }
                if !app.isTerminated {
                    app.forceTerminate()
                }
            }
        }
        Thread.sleep(forTimeInterval: 0.35)
        sendOk(reqId: reqId)
    }

    // MARK: - Stage 2: Download ZIP with URLSessionDownloadDelegate
    private func handleDownloadPackage(reqId: String, urlString: String, fileName: String) {
        guard let url = URL(string: urlString), isAllowedDownloadURL(url) else {
            sendError(reqId: reqId, message: "허용되지 않은 다운로드 주소입니다: \(urlString)")
            return
        }

        do {
            try FileManager.default.createDirectory(at: tempWorkDir, withIntermediateDirectories: true)
        } catch {
            sendError(reqId: reqId, message: "임시 폴더 생성 실패: \(error.localizedDescription)")
            return
        }

        let safeName = URL(fileURLWithPath: fileName).lastPathComponent
        let destURL = tempWorkDir.appendingPathComponent(safeName.isEmpty ? "bodock-macos.zip" : safeName)

        let downloader = PackageDownloader(
            destinationURL: destURL,
            onProgress: { [weak self] percent, downloaded, total in
                self?.sendToWeb([
                    "type": "downloadProgress",
                    "reqId": reqId,
                    "percent": percent,
                    "downloadedBytes": downloaded,
                    "totalBytes": total
                ])
            },
            onComplete: { [weak self] result in
                DispatchQueue.main.async { self?.activeDownloader = nil }
                switch result {
                case .success(let fileURL):
                    self?.sendOk(reqId: reqId, extra: ["zipPath": fileURL.path])
                case .failure(let err):
                    self?.sendError(reqId: reqId, message: "다운로드 실패: \(err.localizedDescription)")
                }
            }
        )
        activeDownloader = downloader
        downloader.start(url: url)
    }

    // MARK: - Stage 3: Extract via /usr/bin/ditto -xk, copy to /Applications/Bo-dock.app (fallback ~/Applications), clear quarantine
    private func handleExtractAndCopyApp(reqId: String, zipPath: String) {
        let fm = FileManager.default
        let resolvedZip = URL(fileURLWithPath: zipPath).resolvingSymlinksInPath().standardizedFileURL.path
        let tempPrefix = tempWorkDir.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard !zipPath.isEmpty, resolvedZip.hasPrefix(tempPrefix), fm.fileExists(atPath: resolvedZip) else {
            sendError(reqId: reqId, message: "허용되지 않거나 존재하지 않는 ZIP 경로입니다.")
            return
        }

        let extractDir = tempWorkDir.appendingPathComponent("extracted", isDirectory: true)
        try? fm.removeItem(at: extractDir)
        do {
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        } catch {
            sendError(reqId: reqId, message: "압축 해제 폴더 생성 실패: \(error.localizedDescription)")
            return
        }

        // Extract with /usr/bin/ditto -xk
        let dittoResult = runProcess("/usr/bin/ditto", ["-xk", zipPath, extractDir.path])
        if dittoResult.exitCode != 0 {
            sendError(reqId: reqId, message: "ZIP 압축 해제 실패 (ditto): \(dittoResult.stderr)")
            return
        }

        // Locate extracted .app bundle
        guard let extractedAppURL = findAppBundle(in: extractDir) else {
            sendError(reqId: reqId, message: "압축 해제된 패키지에서 .app 번들을 찾을 수 없습니다.")
            return
        }

        // Choose /Applications/Bo-dock.app or fallback ~/Applications/Bo-dock.app
        let systemApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let userApps = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Applications", isDirectory: true)

        var targetAppURL: URL
        if fm.isWritableFile(atPath: systemApps.path) {
            targetAppURL = systemApps.appendingPathComponent("Bo-dock.app", isDirectory: true)
        } else {
            try? fm.createDirectory(at: userApps, withIntermediateDirectories: true)
            targetAppURL = userApps.appendingPathComponent("Bo-dock.app", isDirectory: true)
        }

        // Copy bundle (with fallback to ~/Applications if /Applications fails)
        if !installBundle(from: extractedAppURL, to: targetAppURL) {
            try? fm.createDirectory(at: userApps, withIntermediateDirectories: true)
            let fallbackURL = userApps.appendingPathComponent("Bo-dock.app", isDirectory: true)
            if !installBundle(from: extractedAppURL, to: fallbackURL) {
                sendError(reqId: reqId, message: "앱 번들을 Applications 폴더에 복사하지 못했습니다.")
                return
            }
            targetAppURL = fallbackURL
        }

        // Remove macOS quarantine attribute
        _ = runProcess("/usr/bin/xattr", ["-dr", "com.apple.quarantine", targetAppURL.path])

        installedAppPath = targetAppURL.path
        sendOk(reqId: reqId, extra: [
            "installDir": targetAppURL.deletingLastPathComponent().path,
            "appPath": targetAppURL.path
        ])
    }

    private func findAppBundle(in root: URL) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) {
            for case let itemURL as URL in enumerator {
                if itemURL.pathComponents.contains("__MACOSX") {
                    continue
                }
                if itemURL.pathExtension.lowercased() == "app" {
                    candidates.append(itemURL)
                }
            }
        }
        if candidates.isEmpty { return nil }
        candidates.sort { a, b in
            let aName = a.lastPathComponent.lowercased()
            let bName = b.lastPathComponent.lowercased()
            let aPref = (aName == "bo-dock.app" || aName == "bodock.app") ? 0 : 1
            let bPref = (bName == "bo-dock.app" || bName == "bodock.app") ? 0 : 1
            if aPref != bPref { return aPref < bPref }
            if a.pathComponents.count != b.pathComponents.count {
                return a.pathComponents.count < b.pathComponents.count
            }
            return aName < bName
        }
        return candidates.first
    }

    private func installBundle(from source: URL, to destination: URL) -> Bool {
        let fm = FileManager.default
        let nonce = "\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString.prefix(8))"
        let backup = destination.appendingPathExtension("bak-\(nonce)")
        let hadExisting = fm.fileExists(atPath: destination.path)
        do {
            if fm.fileExists(atPath: backup.path) {
                try? fm.removeItem(at: backup)
            }
            if hadExisting {
                try fm.moveItem(at: destination, to: backup)
            }
            do {
                try fm.copyItem(at: source, to: destination)
            } catch {
                if fm.fileExists(atPath: destination.path) {
                    try? fm.removeItem(at: destination)
                }
                let res = runProcess("/usr/bin/ditto", [source.path, destination.path])
                if res.exitCode != 0 { throw error }
            }
            if hadExisting {
                try? fm.removeItem(at: backup)
            }
            return true
        } catch {
            if fm.fileExists(atPath: destination.path) {
                try? fm.removeItem(at: destination)
            }
            if hadExisting, fm.fileExists(atPath: backup.path) {
                try? fm.moveItem(at: backup, to: destination)
            }
            return false
        }
    }

    // MARK: - Stage 4: LaunchAgent Autostart Plist
    private func handleCreateShortcutsAndAutostart(reqId: String, appPath: String, autostart: Bool) {
        let fm = FileManager.default
        let launchAgentsDir = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        let plistURL = launchAgentsDir.appendingPathComponent("\(kLaunchAgentLabel).plist")

        do {
            if autostart {
                try fm.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)
                let plistDict: [String: Any] = [
                    "Label": kLaunchAgentLabel,
                    "ProgramArguments": ["/usr/bin/open", "-a", appPath],
                    "RunAtLoad": true,
                    "KeepAlive": false
                ]
                let plistData = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
                try plistData.write(to: plistURL, options: .atomic)
            } else {
                if fm.fileExists(atPath: plistURL.path) {
                    try fm.removeItem(at: plistURL)
                }
            }

            DispatchQueue.main.async { [weak self] in self?.isBusy = false }
            sendOk(reqId: reqId)
        } catch {
            sendError(reqId: reqId, message: "자동 실행 LaunchAgent 설정 실패: \(error.localizedDescription)")
        }
    }

    // MARK: - Stage 5: Launch Installed App
    private func handleLaunchApp(appPath: String) {
        let appURL = URL(fileURLWithPath: appPath)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true

        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in
            DispatchQueue.main.async {
                self.isBusy = false
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: - Subprocess Helper
    private func runProcess(_ executable: String, _ arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
            proc.waitUntilExit()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            return (
                proc.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }
}

// =============================================================================
// Entry Point
// =============================================================================
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let controller = InstallerController()
app.delegate = controller
app.run()
