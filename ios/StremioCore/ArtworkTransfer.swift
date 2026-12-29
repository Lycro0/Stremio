import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// URLSession delivers chunks on a serial delegate queue. Keep the limit even
/// when Content-Length is absent, compressed or incorrectly advertised.
struct ArtworkResponse {
    static let limit = 16 * 1024 * 1024
    private(set) var data = Data()
    let canStore: Bool

    init?(status: Int, expectedLength: Int64, cacheControl: String) {
        guard (200..<300).contains(status), expectedLength <= Int64(Self.limit) else { return nil }
        let policy = cacheControl.lowercased()
        canStore = !policy.contains("no-store") && !policy.contains("no-cache")
        if expectedLength > 0 { data.reserveCapacity(min(256 * 1024, Int(expectedLength))) }
    }

    mutating func append(_ chunk: Data) -> Bool {
        guard chunk.count <= Self.limit - data.count else { return false }
        data.append(chunk)
        return true
    }
}

/// One shared session preserves connection reuse. The delegate's queue owns
/// both registration and completion, including error and cancellation paths.
final class ArtworkTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = ArtworkTransfer()
    private final class Request {
        var response: ArtworkResponse?
        let continuation: CheckedContinuation<ArtworkResponse?, Never>
        init(_ continuation: CheckedContinuation<ArtworkResponse?, Never>) {
            self.continuation = continuation
        }
    }
    private var requests: [Int: Request] = [:]
    private let queue = OperationQueue()
    private var session: URLSession!

    private override init() {
        super.init()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 5
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 24
        config.urlCache = nil
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }

    func fetch(_ url: URL) async -> ArtworkResponse? {
        let task = session.dataTask(with: url)
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                queue.addOperation { [self] in
                    guard task.state == .suspended else {
                        continuation.resume(returning: nil)
                        return
                    }
                    requests[task.taskIdentifier] = Request(continuation)
                    task.resume()
                }
            }
        }, onCancel: { task.cancel() })
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let request = requests[dataTask.taskIdentifier],
              let http = response as? HTTPURLResponse,
              let result = ArtworkResponse(status: http.statusCode, expectedLength: http.expectedContentLength,
                                           cacheControl: http.value(forHTTPHeaderField: "Cache-Control") ?? "")
        else { completionHandler(.cancel); return }
        request.response = result
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if requests[dataTask.taskIdentifier]?.response?.append(data) != true {
            requests[dataTask.taskIdentifier]?.response = nil
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let request = requests.removeValue(forKey: task.taskIdentifier) else { return }
        let valid = error == nil && request.response?.data.isEmpty == false
        request.continuation.resume(returning: valid ? request.response : nil)
    }
}
