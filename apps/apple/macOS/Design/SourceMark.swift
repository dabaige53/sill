import SillKit
import SwiftUI
import os

struct SourceBrand: Decodable, Sendable {
  let names: [String]
  let kinds: [String]
  private let lowerNames: [String]
  private let lowerKinds: Set<String>
  /// Parsed once on load: hit testing asks a shape for its path on every scroll frame.
  let path: Path

  private enum CodingKeys: CodingKey { case names, kinds, path }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    names = try container.decode([String].self, forKey: .names)
    kinds = try container.decode([String].self, forKey: .kinds)
    lowerNames = names.map { $0.lowercased() }
    lowerKinds = Set(kinds.map { $0.lowercased() })
    path = SVGPathParser(try container.decode(String.self, forKey: .path)).path()
  }

  /// Sorted by key once, so the first match stays stable.
  private static let brands =
    ((try? JSONDecoder().decode(
      [String: SourceBrand].self, from: Data(SourceMarkData.json.utf8))) ?? [:])
    .sorted { $0.key < $1.key }

  private static let matchCache = OSAllocatedUnfairLock(initialState: [String: SourceBrand?]())

  static func matching(name: String, kind: String) -> SourceBrand? {
    let cacheKey = "\(kind)\0\(name)"
    if let cached = matchCache.withLock({ $0[cacheKey] }) { return cached }
    let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let normalizedKind = kind.lowercased()
    let found = brands.first { _, brand in
      brand.lowerKinds.contains(normalizedKind)
        || brand.lowerNames.contains { label in
          normalizedName == label || normalizedName.hasPrefix(label + " · ")
        }
    }?.value
    matchCache.withLock {
      if $0.count > 512 { $0.removeAll(keepingCapacity: true) }
      $0[cacheKey] = found
    }
    return found
  }
}

/// @design source-marks
struct SourceMark: View {
  let name: String
  let kind: String
  var typeIcon: String? = nil
  var size: CGFloat = AppleMetrics.space16

  var body: some View {
    let brand = SourceBrand.matching(name: name, kind: kind)
    if brand == nil, let typeIcon {
      Icon(typeIcon, size: size)
    } else {
      Group {
        if let brand {
          SourceBrandShape(glyph: brand.path).fill(AppleColors.primary)
            .frame(width: size, height: size)
        } else {
          Icon(SourceKind.icon(kind) ?? "link", size: size)
            .foregroundStyle(AppleColors.primary)
        }
      }
      .frame(width: size + AppleMetrics.space4, height: size + AppleMetrics.space4)
      .background(Circle().fill(AppleColors.surface))
    }
  }
}

private struct SourceBrandShape: Shape {
  let glyph: Path
  func path(in rect: CGRect) -> Path {
    glyph.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
  }
}
