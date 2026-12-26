import Foundation

/// The GitHub API and the update.json release attachment share these fields.
struct UpdateRelease: Codable, Equatable {
    let tagName: String
    let body: String?
    let draft: Bool
    let prerelease: Bool

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case body, draft, prerelease
    }

    static let latest = URL(string: "https://github.com/zccxl/LightTab/releases/latest")!
    private static let tags = latest.deletingLastPathComponent().appendingPathComponent("tag")
    fileprivate static let api = URL(string: "https://api.github.com/repos/zccxl/LightTab/releases/latest")!

    var version: String { tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName }
    var page: URL { Self.tags.appendingPathComponent(tagName) }

    private static func components(_ version: String) throws -> [Int] {
        let fields = version.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3 else { throw URLError(.cannotParseResponse) }
        return try fields.map { field in
            guard let n = Int(field), n >= 0, String(n) == field else {
                throw URLError(.cannotParseResponse)
            }
            return n
        }
    }

    private func publishedVersion() throws -> [Int] {
        guard !draft, !prerelease else { throw URLError(.cannotParseResponse) }
        return try Self.components(version)
    }

    func compare(to installed: String) throws -> ComparisonResult {
        let published = try publishedVersion()
        let local = try Self.components(installed)
        if published == local { return .orderedSame }
        return local.lexicographicallyPrecedes(published) ? .orderedDescending : .orderedAscending
    }

    func notes(for language: Language) -> String {
        let full = (body ?? "").replacingOccurrences(of: "\r\n", with: "\n")
        let sections = full.components(separatedBy: "\n---\n")
        let bilingual = sections.count == 2 && sections[1].range(of: "\\p{Han}", options: .regularExpression) != nil
        let text = bilingual ? sections[language == .chinese ? 1 : 0] : full
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func fetch() async throws -> Self {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 18
        let session = URLSession(configuration: config, delegate: GitHubRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await fetch { try await session.data(for: $0) }
    }

    static func fetch(using load: (URLRequest) async throws -> (Data, URLResponse)) async throws -> Self {
        func request(_ url: URL, method: String = "GET") async throws -> (Data, HTTPURLResponse) {
            try Task.checkCancellation()
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("LightTab", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await load(request)
            guard let http = response as? HTTPURLResponse, GitHubRedirects.allows(http.url),
                  data.count <= 512 * 1024 else { throw URLError(.badServerResponse) }
            return (data, http)
        }

        // Anonymous API access can be rate limited on shared networks.
        let attachment = latest.appendingPathComponent("download/update.json")
        for url in [api, attachment] {
            let release: Self
            do {
                let (data, response) = try await request(url)
                guard response.statusCode == 200 else { continue }
                release = try JSONDecoder().decode(Self.self, from: data)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where [.notConnectedToInternet, .cancelled].contains(error.code) {
                throw error
            } catch {
                // Try the next official endpoint. Releases before 1.7 lack update.json.
                continue
            }
            // A tag URL alone cannot tell us if GitHub marked a release as a preview.
            _ = try release.publishedVersion()
            return release
        }
        let (_, response) = try await request(latest, method: "HEAD")
        guard response.statusCode == 200, let target = response.url else {
            throw URLError(.badServerResponse)
        }
        let release = Self(tagName: target.lastPathComponent, body: nil, draft: false, prerelease: false)
        guard target == release.page else { throw URLError(.badServerResponse) }
        _ = try release.publishedVersion()
        return release
    }
}

/// GitHub serves release attachments through signed redirects to its asset hosts.
private final class GitHubRedirects: NSObject, URLSessionTaskDelegate {
    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return false }
        switch url.host {
        case "api.github.com": return url.path == UpdateRelease.api.path
        case "github.com": return url.path.hasPrefix(UpdateRelease.latest.deletingLastPathComponent().path + "/")
        case "release-assets.githubusercontent.com", "objects.githubusercontent.com": return true
        default: return false
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.allows(request.url) ? request : nil)
    }
}
