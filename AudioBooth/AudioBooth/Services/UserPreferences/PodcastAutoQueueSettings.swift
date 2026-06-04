import Foundation

/// Per-podcast configuration controlling whether newly published episodes are
/// automatically added to the playback queue, and where.
struct PodcastAutoQueueSettings: Codable, Equatable {
  /// Where new episodes are inserted in the queue, or `off` when disabled.
  enum Position: String, Codable, CaseIterable, Identifiable {
    case off
    case top
    case bottom

    var id: String { rawValue }

    var title: String {
      switch self {
      case .off: "Off"
      case .top: "Top of Queue"
      case .bottom: "Bottom of Queue"
      }
    }

    var isEnabled: Bool { self != .off }
  }

  /// Where new episodes should be inserted.
  var position: Position

  /// Maximum number of episodes from this podcast allowed in the queue at once.
  /// `0` means no limit. Prevents frequently-publishing podcasts from taking
  /// over the entire queue.
  var maxInQueue: Int

  /// Only episodes published strictly after this timestamp (milliseconds since
  /// epoch) are auto-added. Captured when the setting is enabled so the back
  /// catalog is never dumped into the queue. `nil` means everything published
  /// from now on qualifies.
  var baselinePublishedAt: Int64?

  init(position: Position = .off, maxInQueue: Int = 0, baselinePublishedAt: Int64? = nil) {
    self.position = position
    self.maxInQueue = maxInQueue
    self.baselinePublishedAt = baselinePublishedAt
  }
}

/// Storage wrapper so the per-podcast settings dictionary can be persisted with
/// `@AppStorage`, which requires a `RawRepresentable` whose `RawValue` is `String`.
struct PodcastAutoQueueStore: RawRepresentable, Equatable {
  var settings: [String: PodcastAutoQueueSettings]

  init(settings: [String: PodcastAutoQueueSettings] = [:]) {
    self.settings = settings
  }

  init?(rawValue: String) {
    guard let data = rawValue.data(using: .utf8),
      let decoded = try? JSONDecoder().decode([String: PodcastAutoQueueSettings].self, from: data)
    else {
      return nil
    }
    self.settings = decoded
  }

  var rawValue: String {
    guard let data = try? JSONEncoder().encode(settings),
      let string = String(data: data, encoding: .utf8)
    else {
      return "{}"
    }
    return string
  }
}

/// The selectable cap values surfaced in the UI for `maxInQueue`.
enum PodcastAutoQueueLimit: Int, CaseIterable, Identifiable {
  case none = 0
  case one = 1
  case two = 2
  case three = 3
  case five = 5
  case ten = 10

  var id: Int { rawValue }

  var title: String {
    switch self {
    case .none: String(localized: "No Limit")
    case .one: String(localized: "1 Episode")
    default: String(localized: "\(rawValue) Episodes")
    }
  }
}
