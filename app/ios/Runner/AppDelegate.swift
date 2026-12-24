import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var feedbackChannel: FlutterMethodChannel?
  private var feedbackPlayer: AVAudioPlayer?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    _ = agent_pocket_keep_im_sdk_symbols()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let registrar = engineBridge.applicationRegistrar
    let channel = FlutterMethodChannel(
      name: "com.agentpocket/feedback",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "trigger" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      let sound = (args["sound"] as? Bool) ?? false
      let haptic = (args["haptic"] as? Bool) ?? false
      let kind = (args["kind"] as? String) ?? "done"
      let asset = (args["asset"] as? String) ?? "assets/sounds/agent_done.wav"

      DispatchQueue.main.async {
        if haptic {
          self?.triggerHaptic(kind: kind)
        }
        if sound {
          let key = FlutterDartProject.lookupKey(forAsset: asset)
          self?.playAssetSound(assetKey: key)
        }
        result(nil)
      }
    }
    feedbackChannel = channel

    let updaterChannel = FlutterMethodChannel(
      name: "com.agentpocket/updater",
      binaryMessenger: registrar.messenger()
    )
    updaterChannel.setMethodCallHandler { call, result in
      if call.method == "getAppVersion" {
        let info = Bundle.main.infoDictionary
        let ver = (info?["CFBundleShortVersionString"] as? String) ?? "0.3.3"
        let buildStr = (info?["CFBundleVersion"] as? String) ?? "8"
        let build = Int(buildStr) ?? 8
        result(["version": ver, "build": build])
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func triggerHaptic(kind: String) {
    let generator = UINotificationFeedbackGenerator()
    generator.prepare()
    if kind == "question" {
      generator.notificationOccurred(.warning)
    } else {
      generator.notificationOccurred(.success)
    }
  }

  private func playAssetSound(assetKey: String) {
    guard let path = Bundle.main.path(forResource: assetKey, ofType: nil) else {
      return
    }
    let url = URL(fileURLWithPath: path)
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.ambient, options: [.mixWithOthers])
      try session.setActive(true, options: [])
      let player = try AVAudioPlayer(contentsOf: url)
      player.volume = 0.85
      player.prepareToPlay()
      player.play()
      feedbackPlayer = player
    } catch {
      // Ignore audio errors when device session is unavailable (e.g. phone call).
    }
  }
}
