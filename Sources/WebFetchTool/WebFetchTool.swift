import Foundation
import LiteRTLM

#if canImport(WebFetchCore)
import WebFetchCore
#endif

/// An OpenCode-style `webfetch` tool for LiteRT-LM.
///
/// The model chooses when to call it; the app does not need per-site code. The
/// tool makes a native `URLSession` request, extracts the readable part of the
/// page, and returns compact Markdown, text, or HTML for the model to use.
public struct WebFetchTool: Tool {
  public static let name = "webfetch"

  public static let description = """
    Fetches content from a URL and returns it as markdown, text, or HTML. Use \
    this whenever the user gives you a URL or asks you to read, summarize, or \
    answer questions about a web page. The tool extracts the main readable \
    content and removes scripts, navigation, and boilerplate. It does not run \
    JavaScript, search the web, or access login-protected pages. Only public \
    http and https URLs are supported.
    """

  @ToolParam(description: "The absolute http or https URL to fetch.")
  public var url: String

  @ToolParam(description: "Output format: markdown (default), text, or html.")
  public var format: String = "markdown"

  @ToolParam(description: "Request timeout in seconds, from 1 to 120. Default 30.")
  public var timeout: Int = 30

  @ToolParam(
    description: "Maximum number of characters to return, from 1000 to 50000. Default 8000."
  )
  public var maxChars: Int = 8_000

  public init() {}

  public func run() async throws -> Any {
    let requestedFormat = WebFetchFormat(friendlyName: format) ?? .markdown
    let safeTimeout = min(max(timeout, 1), 120)
    let safeMaxChars = min(max(maxChars, 1_000), 50_000)

    let request = WebFetchRequest(
      url: url,
      format: requestedFormat,
      timeout: safeTimeout,
      maxCharacters: safeMaxChars
    )

    do {
      let result = try await WebFetchService.shared.fetch(request)
      let output: [String: Any] = [
        "url": result.finalURL.absoluteString,
        "title": result.title,
        "content": result.content,
        "truncated": result.truncated,
      ]
      return output
    } catch {
      let message =
        (error as? LocalizedError)?.errorDescription
        ?? error.localizedDescription
      return ["error": message]
    }
  }
}
