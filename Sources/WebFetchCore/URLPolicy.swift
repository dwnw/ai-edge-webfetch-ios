import Foundation

/// URL validation and a small SSRF guard.
///
/// This blocks obvious local/private targets. It is not a complete DNS-rebinding
/// defense; a production server should connect to a resolved, validated IP and
/// re-check every redirect. For an on-device client the main goal is to avoid
/// accidentally reading router pages or loopback services.
public enum URLPolicy {
  public static func validate(_ url: URL) throws {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
      throw WebFetchError.unsupportedScheme
    }

    guard let rawHost = url.host, !rawHost.isEmpty else {
      throw WebFetchError.invalidURL
    }

    guard url.user == nil, url.password == nil else {
      throw WebFetchError.credentialsInURL
    }

    if url.absoluteString.count > 4_096 {
      throw WebFetchError.invalidURL
    }

    let host = rawHost
      .lowercased()
      .trimmingCharacters(in: CharacterSet(charactersIn: ".[]"))

    if host == "localhost"
      || host.hasSuffix(".localhost")
      || host.hasSuffix(".local")
      || host.hasSuffix(".internal")
      || host.hasSuffix(".home.arpa")
    {
      throw WebFetchError.blockedHost
    }

    // Some URL parsers accept a single integer or a shortened IPv4 form (for
    // example `127.1`). Reject those rather than relying on the resolver to
    // normalize them into a loopback/private address.
    if host.allSatisfy({ $0.isNumber }) {
      throw WebFetchError.blockedHost
    }
    let labels = host.split(separator: ".", omittingEmptySubsequences: false)
    if labels.count < 4,
      !labels.isEmpty,
      labels.allSatisfy({ label in
        !label.isEmpty && label.allSatisfy { $0.isNumber }
      })
    {
      throw WebFetchError.blockedHost
    }

    if isPrivateIPv4(host) || isPrivateIPv6(host) {
      throw WebFetchError.blockedHost
    }
  }

  static func isPrivateIPv4(_ host: String) -> Bool {
    let parts = host.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 4 else { return false }

    var octets: [Int] = []
    octets.reserveCapacity(4)
    for part in parts {
      guard !part.isEmpty,
        part.allSatisfy({ $0.isNumber }),
        let value = Int(part),
        (0...255).contains(value)
      else {
        return false
      }
      octets.append(value)
    }

    let first = octets[0]
    let second = octets[1]

    return first == 0
      || first == 10
      || first == 127
      || (first == 100 && (64...127).contains(second))
      || (first == 169 && second == 254)
      || (first == 172 && (16...31).contains(second))
      || (first == 192 && second == 168)
      || (first == 198 && (18...19).contains(second))
      || first >= 224
  }

  static func isPrivateIPv6(_ host: String) -> Bool {
    let value = host.lowercased()

    if value == "::" || value == "::1" {
      return true
    }

    // Unique local addresses (fc00::/7) and link-local addresses (fe80::/10).
    if value.hasPrefix("fc") || value.hasPrefix("fd") {
      return true
    }
    if value.hasPrefix("fe8")
      || value.hasPrefix("fe9")
      || value.hasPrefix("fea")
      || value.hasPrefix("feb")
    {
      return true
    }

    // IPv4-mapped IPv6, e.g. ::ffff:192.168.1.1
    if value.hasPrefix("::ffff:") {
      let mapped = String(value.dropFirst("::ffff:".count))
      return isPrivateIPv4(mapped)
    }

    return false
  }
}
