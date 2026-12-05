import XCTest
@testable import WebFetchCore

final class WebFetchCoreTests: XCTestCase {
  func testMarkdownExtractionDropsChromeAndRewritesRelativeLinks() throws {
    let html = """
      <html>
        <head><title>Example Article</title></head>
        <body>
          <nav>Site menu</nav>
          <article>
            <h1>Hello</h1>
            <p>Read <a href="/docs">the docs</a>.</p>
            <script>alert("no")</script>
          </article>
          <footer>Footer</footer>
        </body>
      </html>
      """

    let result = try HTMLProcessor.process(
      html: html,
      baseURL: URL(string: "https://example.com/start")!,
      format: .markdown
    )

    XCTAssertEqual(result.title, "Example Article")
    XCTAssertTrue(result.content.contains("# Hello"))
    XCTAssertTrue(result.content.contains("[the docs](https://example.com/docs)"))
    XCTAssertFalse(result.content.contains("Site menu"))
    XCTAssertFalse(result.content.contains("Footer"))
    XCTAssertFalse(result.content.contains("alert"))
  }

  func testTextExtraction() throws {
    let html = "<html><body><main><p>One   two</p><p>three</p></main></body></html>"
    let result = try HTMLProcessor.process(
      html: html,
      baseURL: URL(string: "https://example.com")!,
      format: .text
    )

    XCTAssertEqual(result.content, "One two three")
  }

  func testPrivateURLsAreBlocked() {
    let blocked = [
      "http://localhost/",
      "http://127.0.0.1/",
      "http://127.1/",
      "http://10.0.0.1/",
      "http://172.16.0.1/",
      "http://192.168.1.1/",
      "http://169.254.169.254/latest/meta-data/",
      "http://[::1]/",
    ]

    for value in blocked {
      let url = URL(string: value)!
      XCTAssertThrowsError(try URLPolicy.validate(url), "Expected \(value) to be blocked") { error in
        XCTAssertEqual(error as? WebFetchError, .blockedHost)
      }
    }
  }

  func testPublicURLsAreAllowed() throws {
    try URLPolicy.validate(URL(string: "https://example.com/article")!)
    try URLPolicy.validate(URL(string: "http://example.com/article")!)
    try URLPolicy.validate(URL(string: "https://93.184.216.34/")!)
  }

  func testUnsupportedSchemesAreRejected() {
    XCTAssertThrowsError(try URLPolicy.validate(URL(string: "file:///etc/passwd")!)) { error in
      XCTAssertEqual(error as? WebFetchError, .unsupportedScheme)
    }
  }

  func testFormatAliases() {
    XCTAssertEqual(WebFetchFormat(friendlyName: "md")?.rawValue, "markdown")
    XCTAssertEqual(WebFetchFormat(friendlyName: "TXT")?.rawValue, "text")
    XCTAssertEqual(WebFetchFormat(friendlyName: "html")?.rawValue, "html")
    XCTAssertNil(WebFetchFormat(friendlyName: "pdf"))
  }
}
