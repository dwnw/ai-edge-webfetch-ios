import Foundation

/// The format returned by the `webfetch` tool.
public enum WebFetchFormat: String, CaseIterable, Codable, Sendable {
  case markdown
  case text
  case html

  /// Accepts the friendly aliases `md` and `txt` so small models do not have to
  /// remember the exact spelling.
  public init?(friendlyName: String) {
    switch friendlyName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "markdown", "md":
      self = .markdown
    case "text", "txt", "plain", "plaintext":
      self = .text
    case "html":
      self = .html
    default:
      return nil
    }
  }
}

/// A request to fetch and extract a web page.
public struct WebFetchRequest: Sendable, Equatable {
  public var url: String
  public var format: WebFetchFormat
  public var timeout: Int
  public var maxCharacters: Int

  public init(
    url: String,
    format: WebFetchFormat = .markdown,
    timeout: Int = 30,
    maxCharacters: Int = 8_000
  ) {
    self.url = url
    self.format = format
    self.timeout = timeout
    self.maxCharacters = maxCharacters
  }
}

/// The result returned to the model.
public struct WebFetchResult: Sendable, Equatable {
  /// The URL the model asked for.
  public let requestedURL: URL

  /// The URL after redirects.
  public let finalURL: URL

  /// The HTML `<title>`, when the document has one.
  public let title: String

  /// Extracted, normalized, and possibly truncated content.
  public let content: String

  /// The requested output format.
  public let format: WebFetchFormat

  /// Whether `content` was cut at the character limit.
  public let truncated: Bool

  /// The server's MIME type, for diagnostics.
  public let contentType: String

  /// When the page was fetched.
  public let fetchedAt: Date

  public init(
    requestedURL: URL,
    finalURL: URL,
    title: String,
    content: String,
    format: WebFetchFormat,
    truncated: Bool,
    contentType: String,
    fetchedAt: Date = Date()
  ) {
    self.requestedURL = requestedURL
    self.finalURL = finalURL
    self.title = title
    self.content = content
    self.format = format
    self.truncated = truncated
    self.contentType = contentType
    self.fetchedAt = fetchedAt
  }
}

public struct ProcessedHTML: Sendable, Equatable {
  public let title: String
  public let content: String

  public init(title: String, content: String) {
    self.title = title
    self.content = content
  }
}

/// Stable, model-readable errors. `WebFetchTool` returns these as an `error`
/// field instead of throwing across the tool boundary, because some on-device
/// runtimes stop the whole turn when a tool throws.
public enum WebFetchError: LocalizedError, Equatable, Sendable {
  case invalidURL
  case unsupportedScheme
  case credentialsInURL
  case blockedHost
  case httpStatus(Int)
  case unsupportedContentType(String)
  case responseTooLarge(Int64)
  case emptyContent
  case timedOut
  case cancelled
  case transport(String)
  case decodingFailed
  case invalidTimeout
  case invalidCharacterLimit

  public var errorDescription: String? {
    switch self {
    case .invalidURL:
      return "Invalid URL. Provide an absolute http or https URL."
    case .unsupportedScheme:
      return "Unsupported URL scheme. Only http and https are allowed."
    case .credentialsInURL:
      return "URLs containing a username or password are not allowed."
    case .blockedHost:
      return "This host is blocked because it points to a local or private network address."
    case .httpStatus(let code):
      return "The server returned HTTP \(code)."
    case .unsupportedContentType(let type):
      if type.isEmpty {
        return "The server returned an unsupported content type."
      }
      return "Unsupported content type: \(type). Only HTML, text, JSON, XML, and Markdown are supported."
    case .responseTooLarge(let bytes):
      return "The response is too large (\(bytes) bytes). Try a smaller page or a direct article URL."
    case .emptyContent:
      return "The page did not contain readable text."
    case .timedOut:
      return "The request timed out."
    case .cancelled:
      return "The request was cancelled."
    case .transport(let message):
      return "Network error: \(message)"
    case .decodingFailed:
      return "The response could not be decoded as text."
    case .invalidTimeout:
      return "Timeout must be between 1 and 120 seconds."
    case .invalidCharacterLimit:
      return "maxChars must be between 1,000 and 50,000."
    }
  }
}

struct PreparedWebFetchRequest: Sendable {
  let requestedURL: URL
  let format: WebFetchFormat
  let timeout: TimeInterval
  let maxCharacters: Int
  let cacheKey: String

  init(_ request: WebFetchRequest) throws {
    guard (1...120).contains(request.timeout) else {
      throw WebFetchError.invalidTimeout
    }
    guard (1_000...50_000).contains(request.maxCharacters) else {
      throw WebFetchError.invalidCharacterLimit
    }

    let trimmed = request.url.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed), url.host != nil else {
      throw WebFetchError.invalidURL
    }

    try URLPolicy.validate(url)

    self.requestedURL = url
    self.format = request.format
    self.timeout = TimeInterval(request.timeout)
    self.maxCharacters = request.maxCharacters
    self.cacheKey = "\(url.absoluteString)|\(request.format.rawValue)|\(request.maxCharacters)"
  }
}
