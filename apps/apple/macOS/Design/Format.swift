import Foundation
import SillKit
import os

/// Web `atoms/primitives.ts` time and length strings, with the same copy keys.
enum Format {
  private struct DateFormatters: @unchecked Sendable {
    let localDay: DateFormatter
    let isoDate: ISO8601DateFormatter
    let isoFractional: ISO8601DateFormatter
    let isoWhole: ISO8601DateFormatter

    init(calendar: Calendar) {
      let local = DateFormatter()
      local.calendar = calendar
      local.timeZone = .current
      local.dateFormat = "yyyy-MM-dd"
      localDay = local

      let dateOnly = ISO8601DateFormatter()
      dateOnly.formatOptions = [.withFullDate]
      isoDate = dateOnly

      let fractional = ISO8601DateFormatter()
      fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      isoFractional = fractional

      let whole = ISO8601DateFormatter()
      whole.formatOptions = [.withInternetDateTime]
      isoWhole = whole
    }
  }

  private static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "zh_CN")
    return calendar
  }()
  private static let formatters = OSAllocatedUnfairLock(
    initialState: DateFormatters(calendar: calendar))

  static func date(_ milliseconds: Double) -> Date {
    Date(timeIntervalSince1970: milliseconds / 1000)
  }
  static func milliseconds(_ date: Date = .now) -> Double { date.timeIntervalSince1970 * 1000 }

  /// 24-hour clock, e.g. 09:30.
  static func time(_ milliseconds: Double) -> String {
    let parts = calendar.dateComponents([.hour, .minute], from: date(milliseconds))
    return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
  }

  /// 10月20日 周二
  static func dateLabel(_ milliseconds: Double) -> String {
    let value = date(milliseconds)
    let parts = calendar.dateComponents([.month, .day, .weekday], from: value)
    let weekday = calendar.shortWeekdaySymbols[(parts.weekday ?? 1) - 1]
    return "\(parts.month ?? 0)\(Copy.text("web.primitives.1625179badc0"))\(parts.day ?? 0)"
      + "\(Copy.text("web.primitives.453e841e7da3"))\(weekday)"
  }

  /// Content dates on cards and details (Web `shortDay`): 今天, 昨天, then 10/18.
  static func shortDay(_ value: Date, now: Date = .now) -> String {
    if calendar.isDate(value, inSameDayAs: now) { return Copy.text("web.primitives.d5f5a7a01073") }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
      calendar.isDate(value, inSameDayAs: yesterday)
    {
      return Copy.text("web.primitives.0c184871f658")
    }
    let parts = calendar.dateComponents([.year, .month, .day], from: value)
    let day = "\(parts.month ?? 0)/\(parts.day ?? 0)"
    return parts.year == calendar.component(.year, from: now) ? day : "\(parts.year ?? 0)/\(day)"
  }

  /// A content date as a moment: a bare day is that local day, a timestamp is an instant.
  static func localDay(_ value: String) -> Date? {
    guard value.count == 10 else { return parseDate(value) }
    guard parseDate(value) != nil else { return nil }
    return formatters.withLock {
      if $0.localDay.timeZone != .current { $0.localDay.timeZone = .current }
      return $0.localDay.date(from: value)
    }
  }

  /// A reminder's own time: the clock today, the date before it on any other day.
  static func reminderClock(_ at: Double, now: Double) -> String {
    calendar.isDate(date(at), inSameDayAs: date(now))
      ? time(at) : "\(dateLabel(at)) \(time(at))"
  }

  static func eventRelative(start: Double, end: Double, now: Double) -> String {
    let minutes = Int(ceil((start - now) / 60000))
    if minutes > 90 {
      return "\(Int((Double(minutes) / 60).rounded()))\(Copy.text("web.primitives.ec13a671ba0c"))"
    }
    if minutes > 0 { return "\(minutes)\(Copy.text("web.primitives.a63a9dc60e00"))" }
    // An ended event says nothing; the card fades instead.
    return now >= end ? "" : Copy.text("web.primitives.055da4d50c7e")
  }

  static func eventTimely(start: Double, end: Double, now: Double) -> Bool {
    start - now <= 15 * 60000 && now < end
  }

  static func duration(_ seconds: Int) -> String {
    let s = max(0, seconds)
    let h = s / 3600
    let m = (s % 3600) / 60
    let r = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
  }

  /// Shared source-row date. Add the local clock only when the original includes a time.
  static func publication(_ value: String, includeTime: Bool = false, now: Date = .now) -> String? {
    guard let parsed = localDay(value) else { return nil }
    let day = shortDay(parsed, now: now)
    return includeTime && value.count > 10 ? "\(day) \(time(milliseconds(parsed)))" : day
  }

  /// Web `cardDate`: ISO dates and offset timestamps only; offset-less times are ambiguous.
  static func parseDate(_ value: String) -> Date? {
    if value.count == 10,
      value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    {
      return formatters.withLock { $0.isoDate.date(from: value) }
    }
    guard
      value.count > 10,
      value.range(
        of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$"#,
        options: [.regularExpression, .caseInsensitive]) != nil
    else { return nil }
    return formatters.withLock {
      $0.isoFractional.date(from: value) ?? $0.isoWhole.date(from: value)
    }
  }

  static func fileSize(_ bytes: Int?) -> String {
    guard let bytes else { return "" }
    if bytes < 1024 { return "\(bytes) B" }
    if bytes < 1_048_576 { return String(format: "%.1f KB", Double(bytes) / 1024) }
    return String(format: "%.1f MB", Double(bytes) / 1_048_576)
  }
}
