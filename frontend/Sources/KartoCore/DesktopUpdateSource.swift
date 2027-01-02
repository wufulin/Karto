import Foundation

/// Single-use, serial URLSession delegate. No credentials, cookies, or automatic redirects.
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let limit: Int
    private var data = Data()
    private var result: CheckedContinuation<Data, Error>?
    private var failure: UpdateError?

    init(limit: Int) { self.limit = limit }

    func fetch(_ url: URL) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = limit > 1 << 20 ? 300 : 30
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { completion in
                result = completion
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard DesktopUpdateSource.allowsRedirect(from: task.currentRequest?.url, to: request.url)
        else {
            failure = .invalid
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard data.count + chunk.count <= limit else {
            failure = .invalid
            dataTask.cancel()
            return
        }
        data.append(chunk)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let failure { result?.resume(throwing: failure) }
        else if error != nil || (task.response as? HTTPURLResponse)?.statusCode != 200 {
            result?.resume(throwing: UpdateError.network)
        } else { result?.resume(returning: data) }
        result = nil
    }
}

struct DesktopUpdateSource: UpdateSource {
    static func allowsRedirect(from origin: URL?, to destination: URL?) -> Bool {
        guard let origin, origin.host == "github.com", origin.absoluteString.hasPrefix(StableUpdate.releases),
              let url = destination, url.scheme == "https", url.host == "release-assets.githubusercontent.com",
              url.user == nil, url.password == nil, url.port == nil,
              url.path.hasPrefix("/github-production-release-asset/") else { return false }
        return true
    }

    func get(_ url: String, limit: Int) async throws -> Data {
        try Task.checkCancellation()
        guard let endpoint = URL(string: url) else { throw UpdateError.invalid }
        return try await Transfer(limit: limit).fetch(endpoint)
    }

    func systemCheck(_ file: URL) async throws {
        let runner = SystemCommandRunner()
        func team(_ path: String) async -> String? {
            let info = await runner.run(executable: "/usr/bin/codesign", arguments: ["-dvv", path])
            return info.combinedOutput.split(separator: "\n")
                .first { $0.hasPrefix("TeamIdentifier=") }.map { String($0.dropFirst(15)) }
        }
        let valid = await runner.run(executable: "/usr/bin/codesign", arguments: ["--verify", "--strict", file.path])
        guard valid.succeeded, let expected = await team(Bundle.main.bundlePath),
              expected.count == 10, await team(file.path) == expected else { throw UpdateError.system }
        let assessment = await runner.run(executable: "/usr/sbin/spctl", arguments: [
            "--assess", "--type", "open", "--context", "context:primary-signature", "--verbose=4", file.path
        ])
        guard assessment.succeeded, assessment.combinedOutput.contains("Notarized Developer ID") else {
            throw UpdateError.system
        }
        let quarantine = "0081;\(String(Int(Date().timeIntervalSince1970), radix: 16));Karto;\(UUID().uuidString)"
        let marked = await runner.run(executable: "/usr/bin/xattr", arguments: [
            "-w", "com.apple.quarantine", quarantine, file.path
        ])
        guard marked.succeeded else { throw UpdateError.system }
    }
}
