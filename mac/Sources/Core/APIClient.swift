import Foundation

struct APIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Thin async client for the local edidom Python backend.
struct APIClient {
    /// The embedded backend is expected to listen here (uvicorn on :8000).
    let base = URL(string: "http://127.0.0.1:8000")!
    private let session = URLSession.shared

    // MARK: URL building

    func url(_ path: String, _ items: [URLQueryItem] = []) -> URL {
        var comps = URLComponents(
            url: base.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )!
        if !items.isEmpty { comps.queryItems = items }
        return comps.url!
    }

    func fileURL(mediaId: Int) -> URL {
        url("api/media/\(mediaId)/file")
    }

    func renderFileURL(jobId: Int) -> URL {
        url("api/renders/\(jobId)/file")
    }

    func stillURL(mediaId: Int, t: Double, layout: String, style: String) -> URL {
        url("api/media/\(mediaId)/still", [
            URLQueryItem(name: "t", value: String(format: "%.2f", t)),
            URLQueryItem(name: "layout", value: layout),
            URLQueryItem(name: "style", value: style),
        ])
    }

    // MARK: Requests

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        try JSONDecoder().decode(T.self, from: data)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError(message: "Cannot reach the backend on :8000 — \(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError(message: "Unexpected response")
        }
        guard (200..<300).contains(http.statusCode) else {
            // FastAPI errors look like {"detail": "..."}.
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let detail = obj["detail"] as? String {
                throw APIError(message: detail)
            }
            throw APIError(message: "Request failed (HTTP \(http.statusCode))")
        }
        return data
    }

    private func get<T: Decodable>(_ path: String, _ items: [URLQueryItem] = []) async throws -> T {
        try decode(try await send(URLRequest(url: url(path, items))))
    }

    private func post<Body: Encodable, T: Decodable>(_ path: String, _ body: Body) async throws -> T {
        var req = URLRequest(url: url(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        return try decode(try await send(req))
    }

    // MARK: Endpoints

    func health() async throws -> Health { try await get("api/health") }

    func listMedia() async throws -> [Media] { try await get("api/media") }

    func getMedia(_ id: Int) async throws -> Media { try await get("api/media/\(id)") }

    func registerMedia(path: String) async throws -> Media {
        try await post("api/media/register", ["path": path])
    }

    func layouts() async throws -> [Registry] { try await get("api/layouts") }

    func styles() async throws -> [Registry] { try await get("api/styles") }

    func createRender(_ req: RenderRequest) async throws -> RenderResponse {
        try await post("api/renders", req)
    }

    func getJob(_ id: Int) async throws -> RenderJob { try await get("api/jobs/\(id)") }
}
