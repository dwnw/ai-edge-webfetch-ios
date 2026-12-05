import Foundation

private let defaultWebFetchUserAgent =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
  + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 "
  + "Mobile/15E148 Safari/604.1"

/// Native URLSession-based web fetcher.
///
/// This is intentionally not a browser. It sends a normal HTTPS request, follows
/// redirects (with the same URL policy applied to each hop), extracts readable
/// content, and returns a compact result for an on-device model.
public actor WebFetchService {
  public static let shared = WebFetchService()

  private struct CacheEntry {
    let result: WebFetchResult
    let expiresAt: Date
  }

  private let session: URLSession
  private let redirectGuard: RedirectGuard
  private let userAgent: String
  private let cacheTTL: TimeInterval
  private let maxCacheEntries: Int
  private let maxResponseBytes: Int64

  private var cache: [String: CacheEntry] = [:]

  public init(
    userAgent: String = defaultWebFetchUserAgent,
    cacheTTL: TimeInterval = 15 * 60,
    maxCacheEntries: Int = 32,
    maxResponseBytes: Int64 = 5_000_000
  ) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 30
    configuration.timeoutIntervalForResource = 60
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.httpMaximumConnectionsPerHost = 4

    let redirectGuard = RedirectGuard()
    self.redirectGuard = redirectGuard
    self.session = URLSession(
      configuration: configuration,
      delegate: redirectGuard,
      delegateQueue: nil
    )
    self.userAgent = userAgent
    self.cacheTTL = cacheTTL
    self.maxCacheEntries = maxCacheEntries
    self.maxResponseBytes = maxResponseBytes
  }

  public func clearCache() {
    cache.removeAll(keepingCapacity: true)
  }

  public func fetch(_ request: WebFetchRequest) async throws -> WebFetchResult {
    let prepared = try PreparedWebFetchRequest(request)

    if let cached = cachedResult(for: prepared.cacheKey) {
      return cached
    }

    var urlRequest = URLRequest(url: prepared.requestedURL)
    urlRequest.httpMethod = "GET"
    urlRequest.timeoutInterval = prepared.timeout
    urlRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    urlRequest.setValue(
      "text/html,application/xhtml+xml,application/xml;q=0.9,text/plain;q=0.8,application/json;q=0.7,*/*;q=0.5",
      forHTTPHeaderField: "Accept"
    )
    urlRequest.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
    urlRequest.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

    let payload: (Data, URLResponse)
    do {
      payload = try await session.data(for: urlRequest)
    } catch let error as URLError {
      throw mapURLError(error)
    } catch {
      throw WebFetchError.transport(error.localizedDescription)
    }

    let data = payload.0
    let response = payload.1

    guard let http = response as? HTTPURLResponse else {
      throw WebFetchError.transport("The server did not return an HTTP response.")
    }

    let finalURL = response.url ?? prepared.requestedURL
    try URLPolicy.validate(finalURL)

    guard (200...299).contains(http.statusCode) else {
      throw WebFetchError.httpStatus(http.statusCode)
    }

    if http.expectedContentLength > maxResponseBytes {
      throw WebFetchError.responseTooLarge(http.expectedContentLength)
    }
    if Int64(data.count) > maxResponseBytes {
      throw WebFetchError.responseTooLarge(Int64(data.count))
    }

    let mimeType = (http.mimeType ?? "").lowercased()
    let text = try decode(data: data, response: http)
    let isHTML = mimeType.contains("html") || mimeType.contains("xhtml")
    let isText = mimeType.hasPrefix("text/")
      || mimeType.contains("json")
      || mimeType.contains("xml")
      || mimeType.contains("markdown")
      || mimeType.contains("yaml")
      || mimeType.contains("javascript")

    guard isHTML || isText || mimeType.isEmpty || mimeType == "application/octet-stream" else {
      throw WebFetchError.unsupportedContentType(mimeType)
    }

    let result: WebFetchResult
    if isHTML {
      let processed = try HTMLProcessor.process(
        html: text,
        baseURL: finalURL,
        format: prepared.format
      )
      result = makeResult(
        prepared: prepared,
        finalURL: finalURL,
        title: processed.title,
        content: processed.content,
        contentType: mimeType
      )
    } else {
      let content = processPlainText(text, mimeType: mimeType, format: prepared.format)
      result = makeResult(
        prepared: prepared,
        finalURL: finalURL,
        title: "",
        content: content,
        contentType: mimeType
      )
    }

    store(result, for: prepared.cacheKey)
    return result
  }

  private func makeResult(
    prepared: PreparedWebFetchRequest,
    finalURL: URL,
    title: String,
    content: String,
    contentType: String
  ) -> WebFetchResult {
    let limit = prepared.maxCharacters
    let truncated = content.count > limit
    let clipped: String
    if truncated {
      clipped = String(content.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
        + "\n\n[Content truncated at \(limit) characters.]"
    } else {
      clipped = content
    }

    return WebFetchResult(
      requestedURL: prepared.requestedURL,
      finalURL: finalURL,
      title: title,
      content: clipped,
      format: prepared.format,
      truncated: truncated,
      contentType: contentType
    )
  }

  private func decode(data: Data, response: HTTPURLResponse) throws -> String {
    if let charset = response.textEncodingName,
      let encoding = String.Encoding(webFetchIANAName: charset),
      let text = String(data: data, encoding: encoding)
    {
      return text
    }
    if let text = String(data: data, encoding: .utf8) {
      return text
    }
    if let text = String(data: data, encoding: .isoLatin1) {
      return text
    }
    throw WebFetchError.decodingFailed
  }

  private func processPlainText(
    _ input: String,
    mimeType: String,
    format: WebFetchFormat
  ) -> String {
    switch format {
    case .html:
      return TextNormalizer.normalizeHTML(input)
    case .text:
      return TextNormalizer.normalizeText(input)
    case .markdown:
      if mimeType.contains("json") {
        return "```json\n\(input)\n```"
      }
      if mimeType.contains("xml") {
        return "```xml\n\(input)\n```"
      }
      return TextNormalizer.normalizeMarkdown(input)
    }
  }

  private func cachedResult(for key: String) -> WebFetchResult? {
    guard let entry = cache[key] else {
      return nil
    }
    guard entry.expiresAt > Date() else {
      cache.removeValue(forKey: key)
      return nil
    }
    return entry.result
  }

  private func store(_ result: WebFetchResult, for key: String) {
    if cache.count >= maxCacheEntries,
      let oldest = cache.min(by: { $0.value.expiresAt < $1.value.expiresAt })
    {
      cache.removeValue(forKey: oldest.key)
    }
    cache[key] = CacheEntry(result: result, expiresAt: Date().addingTimeInterval(cacheTTL))
  }

  private func mapURLError(_ error: URLError) -> WebFetchError {
    switch error.code {
    case .timedOut:
      return .timedOut
    case .cancelled:
      return .cancelled
    default:
      return .transport(error.localizedDescription)
    }
  }

  public static let defaultUserAgent = defaultWebFetchUserAgent
}

private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    guard let url = request.url else {
      completionHandler(nil)
      return
    }

    do {
      try URLPolicy.validate(url)
      completionHandler(request)
    } catch {
      // Returning nil stops the redirect. The original 3xx response is then
      // surfaced as an HTTP status error by the caller.
      completionHandler(nil)
    }
  }
}

private extension String.Encoding {
  init?(webFetchIANAName: String) {
    switch webFetchIANAName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "utf-8", "utf8":
      self = .utf8
    case "us-ascii", "ascii":
      self = .ascii
    case "iso-8859-1", "latin1", "latin-1":
      self = .isoLatin1
    case "iso-8859-2", "latin2", "latin-2":
      self = .isoLatin2
    case "windows-1252", "cp1252":
      self = .windowsCP1252
    case "shift_jis", "shift-jis", "sjis":
      self = .shiftJIS
    case "euc-jp":
      self = .japaneseEUC
    default:
      return nil
    }
  }
}
