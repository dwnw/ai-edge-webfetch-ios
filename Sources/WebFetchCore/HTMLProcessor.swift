import Foundation
import SwiftSoup

/// Converts an HTML document into the format requested by the model.
public enum HTMLProcessor {
  private static let removableSelector = """
    script, style, noscript, svg, iframe, form, nav, aside, \
    [aria-hidden=true], [hidden], body > header, body > footer, \
    .ad, .ads, .advertisement, .cookie-banner, .newsletter, .sidebar
    """

  private static let contentSelectors = """
    article, main, [role=main], #content, .content, .post-content, \
    .article-content, .entry-content
    """

  public static func process(
    html: String,
    baseURL: URL,
    format: WebFetchFormat
  ) throws -> ProcessedHTML {
    let document = try SwiftSoup.parse(html, baseURL.absoluteString)
    try document.select(removableSelector).remove()

    if let baseHref = try document.select("base[href]").first()?.attr("href"),
      let resolvedBase = URL(string: baseHref, relativeTo: baseURL)?.absoluteURL
    {
      try document.setBaseUri(resolvedBase.absoluteString)
    }

    let title = try document.title().trimmingCharacters(in: .whitespacesAndNewlines)
    let body = document.body()
    let root = try bestContentRoot(in: document, fallback: body)

    guard let root else {
      throw WebFetchError.emptyContent
    }

    let content: String
    switch format {
    case .html:
      content = try root.html()
    case .text:
      content = try root.text()
    case .markdown:
      content = try MarkdownSerializer.render(root)
    }

    let normalized: String
    switch format {
    case .html:
      normalized = TextNormalizer.normalizeHTML(content)
    case .text:
      normalized = TextNormalizer.normalizeText(content)
    case .markdown:
      normalized = TextNormalizer.normalizeMarkdown(content)
    }

    guard !normalized.isEmpty else {
      throw WebFetchError.emptyContent
    }

    return ProcessedHTML(title: title, content: normalized)
  }

  private static func bestContentRoot(
    in document: Document,
    fallback: Element?
  ) throws -> Element? {
    let candidates = try document.select(contentSelectors).array()

    var best = fallback
    var bestLength = 0
    if let fallback {
      bestLength = (try? fallback.text().count) ?? 0
    }

    for candidate in candidates {
      let length = (try? candidate.text().count) ?? 0
      if length > bestLength {
        best = candidate
        bestLength = length
      }
    }

    return best
  }
}

enum TextNormalizer {
  static func normalizeText(_ input: String) -> String {
    input
      .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func normalizeHTML(_ input: String) -> String {
    input
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func normalizeMarkdown(_ input: String) -> String {
    input
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "[ \t]+", with: " ", options: .regularExpression)
      .replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
      .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// A deliberately small HTML-to-Markdown serializer.
///
/// It covers the tags that appear on article-style pages: headings, paragraphs,
/// links, lists, code, blockquotes, images, and simple tables. It is not a
/// complete CommonMark implementation.
enum MarkdownSerializer {
  static func render(_ root: Element) throws -> String {
    var output = ""
    try renderChildren(of: root, into: &output, listDepth: 0)
    return output
  }

  private static func renderChildren(
    of element: Element,
    into output: inout String,
    listDepth: Int
  ) throws {
    for child in element.getChildNodes() {
      try render(node: child, into: &output, listDepth: listDepth)
    }
  }

  private static func render(
    node: Node,
    into output: inout String,
    listDepth: Int
  ) throws {
    if let textNode = node as? TextNode {
      output += textNode.getWholeText()
      return
    }

    guard let element = node as? Element else {
      return
    }

    let tag = element.tagName().lowercased()

    switch tag {
    case "script", "style", "noscript", "svg", "iframe", "form", "nav", "aside":
      return

    case "br":
      output += "\n"

    case "hr":
      output += "\n\n---\n\n"

    case "h1", "h2", "h3", "h4", "h5", "h6":
      let level = Int(tag.dropFirst()) ?? 1
      output += "\n\n" + String(repeating: "#", count: level) + " "
      try renderChildren(of: element, into: &output, listDepth: listDepth)
      output += "\n\n"

    case "p", "div", "section", "article", "main", "figure", "figcaption", "details":
      output += "\n\n"
      try renderChildren(of: element, into: &output, listDepth: listDepth)
      output += "\n\n"

    case "ul", "ol":
      output += "\n"
      let items = element.children().array().filter {
        $0.tagName().lowercased() == "li"
      }
      for (index, item) in items.enumerated() {
        let marker = tag == "ol" ? "\(index + 1). " : "- "
        output += String(repeating: "  ", count: listDepth) + marker
        try renderChildren(of: item, into: &output, listDepth: listDepth + 1)
        output += "\n"
      }
      output += "\n"

    case "li":
      try renderChildren(of: element, into: &output, listDepth: listDepth)

    case "blockquote":
      var inner = ""
      try renderChildren(of: element, into: &inner, listDepth: listDepth)
      let quoted = TextNormalizer.normalizeMarkdown(inner)
        .split(separator: "\n", omittingEmptySubsequences: false)
        .map { "> \($0)" }
        .joined(separator: "\n")
      output += "\n\n" + quoted + "\n\n"

    case "pre":
      let code = try element.text()
      output += "\n\n```\n" + code + "\n```\n\n"

    case "code":
      output += "`" + (try element.text()) + "`"

    case "strong", "b":
      output += "**"
      try renderChildren(of: element, into: &output, listDepth: listDepth)
      output += "**"

    case "em", "i":
      output += "*"
      try renderChildren(of: element, into: &output, listDepth: listDepth)
      output += "*"

    case "a":
      let label = try element.text()
      let href = try element.absUrl("href")
      if href.isEmpty {
        output += label
      } else {
        output += "[\(label.isEmpty ? href : label)](\(href))"
      }

    case "img":
      let alt = try element.attr("alt")
      let src = try element.absUrl("src")
      if !src.isEmpty {
        output += "![\(alt)](\(src))"
      }

    case "table":
      try renderTable(element, into: &output)

    default:
      try renderChildren(of: element, into: &output, listDepth: listDepth)
    }
  }

  private static func renderTable(_ table: Element, into output: inout String) throws {
    let rows = try table.select("tr").array()
    guard !rows.isEmpty else { return }

    output += "\n\n"
    for row in rows {
      let cells = try row.select("th, td").array().map { try $0.text() }
      guard !cells.isEmpty else { continue }
      output += "| " + cells.joined(separator: " | ") + " |\n"
    }
    output += "\n"
  }
}
