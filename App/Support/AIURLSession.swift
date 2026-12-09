import Foundation
import BabyLogKit

/// Direct URLSession. A redirect to a different host is dropped so a key cannot follow it.
final class LockedHostTransport: NSObject, URLSessionTaskDelegate, AITransport {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIClientError.http(-1) }
        return (data, http)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let originalURL = task.originalRequest?.url,
              let nextURL = request.url,
              nextURL.scheme?.lowercased() == "https",
              let originalHost = originalURL.host?.lowercased(),
              let nextHost = nextURL.host?.lowercased(),
              originalHost == nextHost,
              originalURL.port == nextURL.port else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
