import SillKit
import SwiftUI

/// The Web shadow roles (`shadow`, `shadow-hover`, `shadow-sheet`, `shadow-float`, `shadow-glass`).
struct Shadow: ViewModifier {
  enum Kind { case card, hover, sheet, floating, glass, more }
  let kind: Kind
  var visible = true
  @Environment(\.colorScheme) private var scheme
  struct Layer {
    var y: Double = 0
    var blur: Double = 0
    var opacity: Double = 0
  }
  static func layers(for kind: Kind, scheme: ColorScheme) -> (Layer, Layer) {
    let dark = scheme == .dark
    switch kind {
    case .card:
      return (
        .init(
          y: AppleMetrics.shadowCardNearY, blur: AppleMetrics.shadowCardNearBlur,
          opacity: dark ? AppleMetrics.shadowCardDarkOpacity : AppleMetrics.shadowCardNearOpacity),
        .init(
          y: AppleMetrics.shadowCardFarY, blur: AppleMetrics.shadowCardFarBlur,
          opacity: dark ? 0 : AppleMetrics.shadowCardFarOpacity)
      )
    case .hover:
      return (
        .init(
          y: dark ? AppleMetrics.shadowHoverDarkY : AppleMetrics.shadowHoverNearY,
          blur: dark ? AppleMetrics.shadowHoverDarkBlur : AppleMetrics.shadowHoverNearBlur,
          opacity: dark ? AppleMetrics.shadowHoverDarkOpacity : AppleMetrics.shadowHoverNearOpacity),
        .init(
          y: AppleMetrics.shadowHoverFarY, blur: AppleMetrics.shadowHoverFarBlur,
          opacity: dark ? 0 : AppleMetrics.shadowHoverFarOpacity)
      )
    case .sheet:
      return (
        .init(
          y: AppleMetrics.shadowSheetNearY, blur: AppleMetrics.shadowSheetNearBlur,
          opacity: dark ? 0 : AppleMetrics.shadowSheetNearOpacity),
        .init(
          y: AppleMetrics.shadowSheetFarY, blur: AppleMetrics.shadowSheetFarBlur,
          opacity: dark ? AppleMetrics.shadowSheetDarkOpacity : AppleMetrics.shadowSheetFarOpacity)
      )
    case .floating:
      return (
        .init(
          y: AppleMetrics.shadowFloatNearY, blur: AppleMetrics.shadowFloatNearBlur,
          opacity: dark ? AppleMetrics.shadowFloatDarkOpacity : AppleMetrics.shadowFloatNearOpacity),
        .init(
          y: AppleMetrics.shadowFloatFarY, blur: AppleMetrics.shadowFloatFarBlur,
          opacity: dark ? AppleMetrics.shadowFloatDarkOpacity : AppleMetrics.shadowFloatFarOpacity)
      )
    case .glass:
      return (
        .init(
          y: dark ? AppleMetrics.shadowGlassDarkNearY : AppleMetrics.shadowGlassNearY,
          blur: dark ? AppleMetrics.shadowGlassDarkNearBlur : AppleMetrics.shadowGlassNearBlur,
          opacity: dark
            ? AppleMetrics.shadowGlassDarkNearOpacity : AppleMetrics.shadowGlassNearOpacity),
        .init(
          y: dark ? AppleMetrics.shadowGlassDarkFarY : AppleMetrics.shadowGlassFarY,
          blur: dark ? AppleMetrics.shadowGlassDarkFarBlur : AppleMetrics.shadowGlassFarBlur,
          opacity: dark
            ? AppleMetrics.shadowGlassDarkFarOpacity : AppleMetrics.shadowGlassFarOpacity)
      )
    case .more:
      return (
        .init(
          y: AppleMetrics.shadowMoreY, blur: AppleMetrics.shadowMoreBlur,
          opacity: AppleMetrics.shadowMoreOpacity), .init()
      )
    }
  }
  func body(content: Content) -> some View {
    let (near, far) = Self.layers(for: kind, scheme: scheme)
    let color = kind == .floating || kind == .glass ? AppleColors.floatShadow : Color.black
    let showNear = visible && near.opacity > 0
    let showFar = visible && far.opacity > 0
    // CSS blur radius is twice the Gaussian radius SwiftUI uses; skip zero-opacity blurs.
    if showFar {
      content
        .shadow(
          color: showNear ? color.opacity(near.opacity) : .clear,
          radius: showNear ? near.blur / 2 : 0, y: showNear ? near.y : 0
        )
        .shadow(
          color: color.opacity(far.opacity),
          radius: far.blur / 2, y: far.y)
    } else if showNear {
      content
        .shadow(
          color: color.opacity(near.opacity),
          radius: near.blur / 2, y: near.y)
    } else {
      content
    }
  }
}

/// Fills a rounded-rect surface and casts up to two analytic shadows as sibling shapes so Core
/// Animation never offscreen-rasterizes a chained shadow-of-a-shadow during 120Hz scrolling.
struct AnalyticRoundedSurface: View {
  let shape: RoundedRectangle
  let fill: Color
  let shadow: Shadow.Kind
  var visible = true
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let (near, far) = Shadow.layers(for: shadow, scheme: scheme)
    let color = shadow == .floating || shadow == .glass ? AppleColors.floatShadow : Color.black
    let showNear = visible && near.opacity > 0
    let showFar = visible && far.opacity > 0
    ZStack {
      if showFar {
        shape.fill(fill)
          .shadow(color: color.opacity(far.opacity), radius: far.blur / 2, y: far.y)
      }
      shape.fill(fill)
        .shadow(
          color: showNear ? color.opacity(near.opacity) : .clear,
          radius: showNear ? near.blur / 2 : 0, y: showNear ? near.y : 0)
    }
  }
}

extension View {
  /// Native material for floating controls; older systems keep the compatible Sill material.
  @ViewBuilder func desktopGlass<S: InsettableShape>(_ shape: S, interactive: Bool = false)
    -> some View
  {
    if #available(macOS 26.0, *) {
      self.glassEffect(.regular.interactive(interactive), in: shape)
    } else {
      self.glass(shape)
    }
  }

  func shadow(_ kind: Shadow.Kind, visible: Bool = true) -> some View {
    modifier(Shadow(kind: kind, visible: visible))
  }
}

struct DesktopGlassGroup<Content: View>: View {
  @ViewBuilder var content: Content
  var body: some View {
    if #available(macOS 26.0, *) {
      GlassEffectContainer(spacing: AppleMetrics.space8) { content }
    } else {
      content
    }
  }
}

/// Glass: a clear lens over what is below, an edge highlight and a hairline rim (foundation.md).
struct Glass<S: InsettableShape>: ViewModifier {
  let shape: S
  var thick = false
  func body(content: Content) -> some View {
    content.background {
      shape.fill(thick ? AppleColors.glassThick : AppleColors.glass)
        .background(.ultraThinMaterial, in: shape)
        .overlay(shape.strokeBorder(AppleColors.glassEdge, lineWidth: AppleMetrics.lineWidth))
        .overlay(
          shape.inset(by: -AppleMetrics.lineWidth / 2)
            .stroke(AppleColors.glassRim, lineWidth: AppleMetrics.lineWidth / 2)
        )
        .shadow(.glass)
    }
  }
}

extension View {
  func glass<S: InsettableShape>(_ shape: S, thick: Bool = false) -> some View {
    modifier(Glass(shape: shape, thick: thick))
  }
}
