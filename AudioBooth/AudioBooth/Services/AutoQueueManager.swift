import API
import Foundation
import Logging
import Models

/// Detects newly published podcast episodes and automatically adds them to the
/// playback queue according to each podcast's `PodcastAutoQueueSettings`.
///
/// Detection is driven by the existing recent-episodes feed: it runs when the
/// app becomes active and whenever the Latest screen refreshes, so no dedicated
/// background task is required (mirroring how the app already reacts to
/// foreground events). Only episodes published after the moment a podcast's
/// setting was enabled are considered, so the back catalog is never enqueued.
final class AutoQueueManager {
  static let shared = AutoQueueManager()

  private let preferences = UserPreferences.shared
  private let playerManager = PlayerManager.shared
  private var libraries: LibrariesService { Audiobookshelf.shared.libraries }

  private init() {}

  /// Whether at least one podcast currently has auto-queueing enabled.
  private var hasEnabledPodcasts: Bool {
    preferences.podcastAutoQueueSettings.settings.values.contains { $0.position.isEnabled }
  }

  /// Fetches the current library's recent episodes and enqueues any new ones.
  /// Safe to call frequently; it returns early when nothing is configured.
  func refresh() async {
    guard Audiobookshelf.shared.authentication.isAuthenticated else { return }
    guard hasEnabledPodcasts else { return }
    guard libraries.current?.mediaType == .podcast else { return }

    do {
      let recentEpisodes = try await libraries.fetchRecentEpisodes()
      process(recentEpisodes: recentEpisodes)
    } catch {
      AppLogger.player.error("Auto-queue refresh failed: \(error)")
    }
  }

  /// Processes an already-fetched list of recent episodes, enqueueing new ones
  /// for podcasts that have auto-queueing enabled.
  @MainActor
  func process(recentEpisodes: [RecentEpisode]) {
    guard hasEnabledPodcasts else { return }

    let grouped = Dictionary(grouping: recentEpisodes) { $0.libraryItemID }

    for (podcastID, episodes) in grouped {
      let setting = preferences.podcastAutoQueueSetting(for: podcastID)
      guard setting.position.isEnabled else { continue }
      processPodcast(podcastID: podcastID, setting: setting, episodes: episodes)
    }
  }

  @MainActor
  private func processPodcast(
    podcastID: String,
    setting: PodcastAutoQueueSettings,
    episodes: [RecentEpisode]
  ) {
    let baseline = setting.baselinePublishedAt ?? nowMilliseconds

    // Episodes published after the baseline are the new ones we may enqueue.
    let newEpisodes =
      episodes
      .filter { ($0.episode.publishedAt ?? .min) > baseline }
      .sorted { ($0.episode.publishedAt ?? .min) < ($1.episode.publishedAt ?? .min) }

    guard !newEpisodes.isEmpty else { return }

    // Skip episodes already finished; the player de-duplicates everything else.
    let enqueueable = newEpisodes.filter {
      MediaProgress.progress(for: $0.episode.id) < 1.0
    }

    // Respect the per-podcast cap so frequent publishers can't take over the queue.
    let existingCount = playerManager.queueCount(forPodcastID: podcastID)
    let slots: Int
    if setting.maxInQueue == 0 {
      slots = enqueueable.count
    } else {
      slots = max(0, setting.maxInQueue - existingCount)
    }

    // Keep the newest episodes when the cap would otherwise be exceeded.
    let toEnqueue = slots >= enqueueable.count ? enqueueable : Array(enqueueable.suffix(slots))
    let position: QueuePosition = setting.position == .top ? .top : .bottom

    for recent in toEnqueue {
      let item = QueueItem(
        bookID: recent.episode.id,
        title: recent.episode.title,
        details: durationText(for: recent.episode.duration),
        coverURL: recent.coverURL(),
        podcastID: podcastID
      )
      playerManager.addToQueue(item, position: position)
    }

    if !toEnqueue.isEmpty {
      AppLogger.player.info(
        "Auto-queued \(toEnqueue.count) new episode(s) for podcast \(podcastID) at \(setting.position.rawValue)"
      )
    }

    // Advance the baseline past every episode we considered so they are never
    // re-evaluated, even ones skipped because of the cap.
    let newestSeen = newEpisodes.compactMap { $0.episode.publishedAt }.max()
    if let newestSeen, newestSeen > baseline {
      var updated = setting
      updated.baselinePublishedAt = newestSeen
      preferences.setPodcastAutoQueueSetting(updated, for: podcastID)
    }
  }

  private var nowMilliseconds: Int64 {
    Int64(Date().timeIntervalSince1970 * 1000)
  }

  private func durationText(for duration: Double?) -> String? {
    guard let duration, duration > 0 else { return nil }
    return Duration.seconds(duration).formatted(
      .units(allowed: [.hours, .minutes], width: .narrow)
    )
  }
}
