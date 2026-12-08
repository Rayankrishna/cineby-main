import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    BuiltInSubtitleBlocker.shared.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}

/// Keeps AVPlayer from drawing a stream's own subtitles.
///
/// The player draws subtitles itself, in Flutter (SubtitleText in
/// player_ui.dart), and Settings → Subtitles → Off turns those off. But
/// AVPlayer also shows a subtitle track built into the stream whenever it
/// decides to: when the stream marks the track forced or default, or the
/// phone's language and caption settings call for it. Those were drawn on
/// top of or next to the app's subtitles and stayed after Off. So every
/// player item gets its built-in subtitles turned off and their rendering
/// suppressed, leaving the app's subtitles as the only ones on screen.
final class BuiltInSubtitleBlocker {
  static let shared = BuiltInSubtitleBlocker()

  private var observers: [NSObjectProtocol] = []
  private let handled = NSHashTable<AVPlayerItem>.weakObjects()

  func start() {
    guard observers.isEmpty else { return }
    // video_player creates the items, so there's no direct hook; these are
    // posted for every item early in playback (a new HLS access log entry
    // as loading starts) and whenever AVPlayer picks a track by itself.
    let names: [Notification.Name] = [
      AVPlayerItem.newAccessLogEntryNotification,
      AVPlayerItem.mediaSelectionDidChangeNotification,
      AVPlayerItem.timeJumpedNotification,
    ]
    observers = names.map { name in
      NotificationCenter.default.addObserver(
        forName: name, object: nil, queue: .main
      ) { [weak self] note in
        guard let item = note.object as? AVPlayerItem else { return }
        self?.block(item)
      }
    }
  }

  private func block(_ item: AVPlayerItem) {
    if !handled.contains(item) {
      handled.add(item)
      // An output that takes the subtitle text and asks AVPlayer not to
      // draw it. Covers anything still selected, e.g. forced subtitles.
      let output = AVPlayerItemLegibleOutput()
      output.suppressesPlayerRendering = true
      item.add(output)
    }
    // Deselect the built-in track too, so its files aren't downloaded.
    Task { @MainActor in
      guard
        let group = try? await item.asset.loadMediaSelectionGroup(for: .legible),
        group.allowsEmptySelection,
        item.currentMediaSelection.selectedMediaOption(in: group) != nil
      else { return }
      item.select(nil, in: group)
    }
  }
}
