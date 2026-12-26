import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import Darwin
import Flutter
import MediaPlayer
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Native AKE socket channels (IP TTL 3, plan 28).
    if let akeRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "AkeSocketChannels")
    {
      AkeSocketHub.shared.register(messenger: akeRegistrar.messenger())
    }
    // Native wakelock channel (plan 35).
    if let wakelockRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "WakelockChannels")
    {
      WakelockHub.shared.register(messenger: wakelockRegistrar.messenger())
    }
    // Native share sheet channel (plan 46).
    if let shareRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "ShareChannels")
    {
      ShareHub.shared.register(messenger: shareRegistrar.messenger())
    }
    // Native ARIB built-in chime sound channel.
    if let aribSoundRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "AribSoundChannels")
    {
      AribSoundHub.shared.register(messenger: aribSoundRegistrar.messenger())
    }
    // Native iOS / iPadOS Picture-in-Picture bridge.
    if let pipRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "IosPipChannels")
    {
      IosPipHub.shared.register(messenger: pipRegistrar.messenger())
    }
    // Native local notifications & background grace task bridge.
    if let bgNotifyRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "LocalNotificationChannels")
    {
      LocalNotificationHub.shared.register(messenger: bgNotifyRegistrar.messenger())
    }
    // Native external browser channel (plan 154).
    if let browserRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "ExternalBrowserChannels")
    {
      ExternalBrowserHub.shared.register(messenger: browserRegistrar.messenger())
    }
    // Native app icon channel (plan 173 + Katte-ban default).
    if let appIconRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "AppIconChannels")
    {
      AppIconHub.shared.register(messenger: appIconRegistrar.messenger())
    }
    // Native iOS 26+ Liquid Glass floating 6-tab bottom bar (Approach C).
    if let liquidGlassRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "IosLiquidGlassBarPlugin")
    {
      liquidGlassRegistrar.register(
        IosLiquidGlassNavBarFactory(messenger: liquidGlassRegistrar.messenger()),
        withId: IosLiquidGlassNavBarFactory.viewType
      )
    }
  }
}

/// Native wakelock channel (plan 35): flips
/// `UIApplication.isIdleTimerDisabled` and returns the value read
/// back immediately afterwards, so the Dart side can prove from
/// the debug log whether the setting actually stuck.
///
/// This replaces wakelock_plus: in the build-13 field test
/// (iPhone, LiveContainer) the device slept mid-playback although
/// every enable had reported success — the plugin never reads the
/// value back, so a request the platform ignored was
/// indistinguishable from one that worked. Method channel
/// handlers are delivered on the main thread, so touching
/// UIApplication here is safe.
final class WakelockHub {
  static let shared = WakelockHub()

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/wakelock", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setKeepAwake":
        let args = call.arguments as? [String: Any] ?? [:]
        let keepAwake = args["keepAwake"] as? Bool ?? false
        UIApplication.shared.isIdleTimerDisabled = keepAwake
        result(UIApplication.shared.isIdleTimerDisabled)
      case "getKeepAwake":
        result(UIApplication.shared.isIdleTimerDisabled)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// Native share sheet channel (plan 46): presents
/// UIActivityViewController for the staged debug log copies, so
/// logs recorded on a directly sideloaded install — whose app
/// container cannot be pulled off the device the way a
/// LiveContainer container can — still leave the device.
///
/// The Dart side stages copies under the temporary directory and
/// passes their paths. On iPad the sheet is a popover and
/// presentation crashes without an anchor, so the Dart side also
/// passes the tapped tile's rect (in the Flutter view's
/// coordinates, which are the presenter's view coordinates).
final class ShareHub {
  static let shared = ShareHub()

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/share_files", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "shareFiles":
        let args = call.arguments as? [String: Any] ?? [:]
        let paths = args["paths"] as? [String] ?? []
        guard !paths.isEmpty else {
          result(
            FlutterError(
              code: "no_files", message: "no files to share", details: nil))
          return
        }
        guard let presenter = ShareHub.topViewController() else {
          result(
            FlutterError(
              code: "no_presenter",
              message: "no view controller to present from", details: nil))
          return
        }
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let activity = UIActivityViewController(
          activityItems: urls, applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
          popover.sourceView = presenter.view
          let x = args["originX"] as? Double ?? Double(presenter.view.bounds.midX)
          let y = args["originY"] as? Double ?? Double(presenter.view.bounds.midY)
          let width = args["originWidth"] as? Double ?? 0
          let height = args["originHeight"] as? Double ?? 0
          popover.sourceRect = CGRect(
            x: x, y: y, width: width, height: height)
        }
        presenter.present(activity, animated: true)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func topViewController() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
    var controller = window?.rootViewController
    while let presented = controller?.presentedViewController {
      controller = presented
    }
    return controller
  }
}

/// Native external browser channel (plan 154): opens nasneHOME or other URLs
/// in Safari and reports whether UIKit accepted the open request.
final class ExternalBrowserHub {
  static let shared = ExternalBrowserHub()

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/external_browser",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "openUrl":
        guard let urlString = call.arguments as? String,
          let url = URL(string: urlString)
        else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { success in
          result(success)
        }
      case "canOpenUrl":
        guard let urlString = call.arguments as? String,
          let url = URL(string: urlString)
        else {
          result(false)
          return
        }
        result(UIApplication.shared.canOpenURL(url))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

final class AribSoundHub {
  static let shared = AribSoundHub()
  private var player: AVAudioPlayer?
  private var toneEngine: AVAudioEngine?
  private var toneNode: AVAudioSourceNode?
  private let toneLock = NSLock()
  private var toneActive = false
  private var toneTargetHz: Double = 440.0
  private var toneCurrentHz: Double = 440.0
  private var tonePhase: Double = 0.0
  private var toneEnvelope: Double = 0.0

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/arib_sound", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "playWav":
        let args = call.arguments as? [String: Any] ?? [:]
        guard let typed = args["wav"] as? FlutterStandardTypedData else {
          result(false)
          return
        }
        do {
          let session = AVAudioSession.sharedInstance()
          try session.setCategory(.playback, options: [.mixWithOthers])
          try session.setActive(true)
          self?.player?.stop()
          let next = try AVAudioPlayer(data: typed.data)
          next.prepareToPlay()
          let ok = next.play()
          self?.player = next
          result(ok)
        } catch {
          result(false)
        }
      case "setAntennaTone":
        let args = call.arguments as? [String: Any] ?? [:]
        let freq = (args["frequencyHz"] as? NSNumber)?.doubleValue ?? 0.0
        result(self?.setAntennaTone(frequencyHz: freq) ?? false)
      case "stopAntennaTone":
        self?.stopAntennaTone()
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func setAntennaTone(frequencyHz: Double) -> Bool {
    guard frequencyHz.isFinite && frequencyHz > 0 else {
      stopAntennaTone()
      return true
    }
    let clamped = min(max(frequencyHz, 120.0), 3000.0)
    toneLock.lock()
    let wasActive = toneActive
    toneTargetHz = clamped
    if !wasActive {
      toneCurrentHz = clamped
      toneActive = true
    }
    toneLock.unlock()
    if toneEngine?.isRunning == true {
      return true
    }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, options: [.mixWithOthers])
      try session.setActive(true)
      let engine = AVAudioEngine()
      let sampleRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
      let sr = sampleRate > 0 ? sampleRate : 44100.0
      guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1) else {
        return false
      }
      let twoPi = 2.0 * Double.pi
      let envStep = 1.0 / (sr * 0.020)
      let glideAlpha = 0.00055
      let source = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
        guard let self = self else { return noErr }
        let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
        self.toneLock.lock()
        let active = self.toneActive
        let target = self.toneTargetHz
        var current = self.toneCurrentHz
        var phase = self.tonePhase
        var env = self.toneEnvelope
        self.toneLock.unlock()

        for frame in 0..<Int(frameCount) {
          current += (target - current) * glideAlpha
          if active {
            env = min(1.0, env + envStep)
          } else {
            env = max(0.0, env - envStep)
          }
          phase += twoPi * current / sr
          if phase >= twoPi { phase -= twoPi }
          let sample = Float(sin(phase) * env * 0.20)
          for buf in abl {
            guard let ptr = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
            ptr[frame] = sample
          }
        }

        self.toneLock.lock()
        self.toneCurrentHz = current
        self.tonePhase = phase
        self.toneEnvelope = env
        self.toneLock.unlock()
        return noErr
      }
      engine.attach(source)
      engine.connect(source, to: engine.mainMixerNode, format: format)
      try engine.start()
      toneEngine = engine
      toneNode = source
      return true
    } catch {
      stopAntennaTone()
      return false
    }
  }

  private func stopAntennaTone() {
    toneLock.lock()
    toneActive = false
    toneEnvelope = 0.0
    toneLock.unlock()
    toneEngine?.stop()
    if let node = toneNode {
      toneEngine?.detach(node)
    }
    toneNode = nil
    toneEngine = nil
  }
}

private final class SampleBufferVideoView: UIView {
  override class var layerClass: AnyClass {
    AVSampleBufferDisplayLayer.self
  }

  var sampleBufferDisplayLayer: AVSampleBufferDisplayLayer {
    layer as! AVSampleBufferDisplayLayer
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .black
    isOpaque = true
    isUserInteractionEnabled = false
    sampleBufferDisplayLayer.videoGravity = .resizeAspect
    sampleBufferDisplayLayer.backgroundColor = UIColor.black.cgColor
    var timebase: CMTimebase?
    if CMTimebaseCreateWithSourceClock(
      allocator: kCFAllocatorDefault,
      sourceClock: CMClockGetHostTimeClock(),
      timebaseOut: &timebase
    ) == noErr, let tb = timebase {
      CMTimebaseSetTime(tb, time: CMClockGetTime(CMClockGetHostTimeClock()))
      CMTimebaseSetRate(tb, rate: 1.0)
      sampleBufferDisplayLayer.controlTimebase = tb
    }
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

/// Bridges an active libmpv player handle to native iOS / iPadOS
/// AVPictureInPictureController via software rendering into an
/// AVSampleBufferDisplayLayer while Flutter's OpenGL ES VideoOutput is detached.
final class IosPipHub: NSObject, FlutterStreamHandler,
  AVPictureInPictureControllerDelegate,
  AVPictureInPictureSampleBufferPlaybackDelegate
{
  static let shared = IosPipHub()

  private typealias MpvRenderContextCreateFn = @convention(c) (
    UnsafeMutablePointer<OpaquePointer?>?,
    OpaquePointer?,
    UnsafeMutableRawPointer?
  ) -> Int32
  private typealias MpvRenderContextSetUpdateCallbackFn = @convention(c) (
    OpaquePointer?,
    (@convention(c) (UnsafeMutableRawPointer?) -> Void)?,
    UnsafeMutableRawPointer?
  ) -> Void
  private typealias MpvRenderContextRenderFn = @convention(c) (
    OpaquePointer?,
    UnsafeMutableRawPointer?
  ) -> Int32
  private typealias MpvRenderContextFreeFn = @convention(c) (
    OpaquePointer?
  ) -> Void
  private typealias MpvSetPropertyStringFn = @convention(c) (
    OpaquePointer?,
    UnsafePointer<CChar>?,
    UnsafePointer<CChar>?
  ) -> Int32

  private static let paramInvalid: Int32 = 0
  private static let paramApiType: Int32 = 1
  private static let paramSwSize: Int32 = 17
  private static let paramSwFormat: Int32 = 18
  private static let paramSwStride: Int32 = 19
  private static let paramSwPointer: Int32 = 20

  private static func packMpvRenderParams(
    _ items: [(Int32, UnsafeMutableRawPointer?)]
  ) -> [UInt64] {
    var words: [UInt64] = []
    words.reserveCapacity((items.count + 1) * 2)
    for (typeVal, ptr) in items {
      words.append(UInt64(UInt32(bitPattern: typeVal)))
      words.append(ptr.map { UInt64(UInt(bitPattern: $0)) } ?? 0)
    }
    words.append(0)
    words.append(0)
    return words
  }

  private var methodChannel: FlutterMethodChannel?
  private var eventSink: FlutterEventSink?

  private var mpvCreateFn: MpvRenderContextCreateFn?
  private var mpvSetUpdateCallbackFn: MpvRenderContextSetUpdateCallbackFn?
  private var mpvRenderFn: MpvRenderContextRenderFn?
  private var mpvFreeFn: MpvRenderContextFreeFn?
  private var mpvSetPropertyStringFn: MpvSetPropertyStringFn?
  private var mpvDlHandle: UnsafeMutableRawPointer?

  private let renderQueue = DispatchQueue(label: "com.markun.tmhb.iospip.render")
  private let stateLock = NSLock()
  private var isShuttingDown = false
  private var renderInFlight = false
  private var needsAnotherRender = false
  private var renderedFrameCount = 0
  private var hasEnqueuedFirstFrame = false

  private var renderContext: OpaquePointer?
  private var pixelBufferPool: CVPixelBufferPool?
  private var renderWidth: Int32 = 640
  private var renderHeight: Int32 = 360

  private var hostView: SampleBufferVideoView?
  private var displayLayer: AVSampleBufferDisplayLayer?
  private var pipController: AVPictureInPictureController?
  private var pipPossibleTimer: Timer?
  private var pendingStartResult: FlutterResult?
  private var activeSessionToken: Int = 0
  private var activeMpvHandle: OpaquePointer?
  private var isPlayingState: Bool = true
  private var isLiveState: Bool = false
  private var restoringUI: Bool = false
  private var lastStartFailedBecauseContextBusy: Bool = false
  private var remoteCommandsRegistered: Bool = false
  private var playCommandTarget: Any?
  private var pauseCommandTarget: Any?
  private var togglePlayPauseCommandTarget: Any?
  private var skipBackwardCommandTarget: Any?
  private var skipForwardCommandTarget: Any?
  private var nowPlayingTitle: String = ""
  private var nowPlayingSubtitle: String = ""
  private var nowPlayingDuration: Double?
  private var nowPlayingElapsed: Double?
  private var pipStartBgTaskId: UIBackgroundTaskIdentifier = .invalid
  private var pipCloseBgTaskId: UIBackgroundTaskIdentifier = .invalid

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/pip", binaryMessenger: messenger)
    methodChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
    }
    let events = FlutterEventChannel(
      name: "com.markun.tmhb/pip_events", binaryMessenger: messenger)
    events.setStreamHandler(self)
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isSupported":
      result(AVPictureInPictureController.isPictureInPictureSupported())
    case "setAutoPipEnabled":
      result(true)
    case "updatePlaybackState":
      let args = call.arguments as? [String: Any] ?? [:]
      if let playing = args["isPlaying"] as? Bool {
        isPlayingState = playing
      }
      if let live = args["isLive"] as? Bool {
        isLiveState = live
      }
      DispatchQueue.main.async { [weak self] in
        self?.pipController?.invalidatePlaybackState()
        self?.refreshNowPlayingRateOnMain()
      }
      result(true)
    case "updateNowPlaying":
      let args = call.arguments as? [String: Any] ?? [:]
      let title = (args["title"] as? String) ?? ""
      let subtitle = (args["subtitle"] as? String) ?? ""
      let playing = (args["isPlaying"] as? Bool) ?? true
      let live = (args["isLive"] as? Bool) ?? false
      let durationSec = (args["durationSeconds"] as? NSNumber)?.doubleValue
      let elapsedSec = (args["elapsedSeconds"] as? NSNumber)?.doubleValue
      DispatchQueue.main.async { [weak self] in
        self?.updateNowPlayingOnMain(
          title: title,
          subtitle: subtitle,
          isPlaying: playing,
          isLive: live,
          durationSeconds: durationSec,
          elapsedSeconds: elapsedSec
        )
      }
      result(true)
    case "clearNowPlaying":
      DispatchQueue.main.async { [weak self] in
        self?.clearNowPlayingOnMain()
      }
      result(true)
    case "enterPip":
      let args = call.arguments as? [String: Any] ?? [:]
      let aspectW = max(1, (args["aspectWidth"] as? NSNumber)?.intValue ?? 16)
      let aspectH = max(1, (args["aspectHeight"] as? NSNumber)?.intValue ?? 9)
      let handleVal = (args["mpvHandle"] as? NSNumber)?.int64Value ?? 0
      let playing = args["isPlaying"] as? Bool ?? true
      let live = args["isLive"] as? Bool ?? false
      let hwdec = args["hwdec"] as? String ?? "auto-copy"
      startPip(
        mpvHandleValue: handleVal,
        aspectWidth: aspectW,
        aspectHeight: aspectH,
        isPlaying: playing,
        isLive: live,
        hwdec: hwdec,
        result: result
      )
    case "lastStartContextBusy":
      result(lastStartFailedBecauseContextBusy)
    case "exitPip":
      stopPip(userRequested: true)
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func resolveMpvSymbols() -> Bool {
    if mpvCreateFn != nil && mpvSetUpdateCallbackFn != nil
      && mpvRenderFn != nil && mpvFreeFn != nil
    {
      return true
    }

    func lookup(_ name: String) -> UnsafeMutableRawPointer? {
      if let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) {
        return sym
      }
      if mpvDlHandle == nil {
        for candidate in [
          "@rpath/Mpv.framework/Mpv",
          "Mpv.framework/Mpv",
        ] {
          if let h = dlopen(candidate, RTLD_LAZY | RTLD_NOLOAD)
            ?? dlopen(candidate, RTLD_LAZY)
          {
            mpvDlHandle = h
            break
          }
        }
      }
      if let h = mpvDlHandle {
        return dlsym(h, name)
      }
      return nil
    }

    guard
      let pCreate = lookup("mpv_render_context_create"),
      let pUpdate = lookup("mpv_render_context_set_update_callback"),
      let pRender = lookup("mpv_render_context_render"),
      let pFree = lookup("mpv_render_context_free")
    else {
      return false
    }

    mpvCreateFn = unsafeBitCast(pCreate, to: MpvRenderContextCreateFn.self)
    mpvSetUpdateCallbackFn = unsafeBitCast(
      pUpdate, to: MpvRenderContextSetUpdateCallbackFn.self)
    mpvRenderFn = unsafeBitCast(pRender, to: MpvRenderContextRenderFn.self)
    mpvFreeFn = unsafeBitCast(pFree, to: MpvRenderContextFreeFn.self)
    if let pSetPropStr = lookup("mpv_set_property_string") {
      mpvSetPropertyStringFn = unsafeBitCast(
        pSetPropStr, to: MpvSetPropertyStringFn.self)
    }
    return true
  }

  private static func activeWindowAndRootView() -> (UIWindow, UIView)? {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
      ?? UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
        .first
    guard let win = window, let root = win.rootViewController?.view else { return nil }
    return (win, root)
  }

  private static func insertBehindRootView(
    _ videoView: UIView,
    in window: UIWindow,
    rootView: UIView
  ) {
    if let container = rootView.superview {
      container.insertSubview(videoView, belowSubview: rootView)
    } else {
      window.insertSubview(videoView, at: 0)
    }
  }

  private static func inlineVideoFrame(
    for rootView: UIView,
    aspectWidth: Int = 16,
    aspectHeight: Int = 9
  ) -> CGRect {
    let bounds = rootView.bounds
    let targetW = max(320.0, bounds.width)
    let ratio = CGFloat(max(1, aspectHeight)) / CGFloat(max(1, aspectWidth))
    let targetH = min(max(180.0, bounds.height), (targetW * ratio).rounded())
    return CGRect(x: 0.0, y: 0.0, width: targetW, height: targetH)
  }

  private func computeRenderDimensions(aspectW: Int, aspectH: Int) -> (Int32, Int32) {
    let baseWidth = 640.0
    let rawHeight = baseWidth * Double(aspectH) / Double(aspectW)
    let w = max(160, Int(((baseWidth / 16.0).rounded()) * 16.0))
    let h = max(120, Int(((rawHeight / 2.0).rounded()) * 2.0))
    return (Int32(w), Int32(h))
  }

  private func createPixelBufferPool(width: Int32, height: Int32) -> CVPixelBufferPool? {
    let poolAttrs = [
      kCVPixelBufferPoolMinimumBufferCountKey: 3
    ] as CFDictionary
    let bufAttrs = [
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey: Int(width),
      kCVPixelBufferHeightKey: Int(height),
      kCVPixelBufferBytesPerRowAlignmentKey: 64,
      kCVPixelBufferMetalCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
    ] as CFDictionary
    var pool: CVPixelBufferPool?
    let status = CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs, bufAttrs, &pool)
    return status == kCVReturnSuccess ? pool : nil
  }

  private func setMpvStringProperty(
    _ handlePtr: OpaquePointer,
    name: String,
    value: String
  ) {
    guard let setFn = mpvSetPropertyStringFn else { return }
    name.withCString { nPtr in
      value.withCString { vPtr in
        _ = setFn(handlePtr, nPtr, vPtr)
      }
    }
  }

  private func createAndAttachMpvRenderContext(
    handlePtr: OpaquePointer,
    token: Int,
    hwdec: String,
    onCompleteOnMain: @escaping (Bool) -> Void
  ) {
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self = self, let createFn = self.mpvCreateFn,
        let setCbFn = self.mpvSetUpdateCallbackFn
      else {
        DispatchQueue.main.async { onCompleteOnMain(false) }
        return
      }

      var createdCtx: OpaquePointer?
      for attempt in 0..<40 {
        self.stateLock.lock()
        let aborted = self.isShuttingDown || self.activeSessionToken != token
        self.stateLock.unlock()
        if aborted {
          DispatchQueue.main.async { onCompleteOnMain(false) }
          return
        }

        let apiType = strdup("sw")
        var paramWords = IosPipHub.packMpvRenderParams([
          (IosPipHub.paramApiType, apiType.map { UnsafeMutableRawPointer($0) }),
        ])
        var ctxOut: OpaquePointer?
        let rc = paramWords.withUnsafeMutableBytes { buf in
          createFn(&ctxOut, handlePtr, buf.baseAddress)
        }
        free(apiType)
        if rc >= 0, let validCtx = ctxOut {
          createdCtx = validCtx
          break
        }
        if attempt < 39 {
          Thread.sleep(forTimeInterval: 0.025)
        }
      }

      guard let validCtx = createdCtx else {
        DispatchQueue.main.async { [weak self] in
          guard let self = self, self.activeSessionToken == token else {
            onCompleteOnMain(false)
            return
          }
          self.lastStartFailedBecauseContextBusy = true
          self.setMpvStringProperty(handlePtr, name: "vid", value: "auto")
          onCompleteOnMain(false)
        }
        return
      }

      self.stateLock.lock()
      let stillActive = !self.isShuttingDown && self.activeSessionToken == token
      if stillActive {
        self.renderContext = validCtx
      }
      self.stateLock.unlock()

      if !stillActive {
        self.mpvFreeFn?(validCtx)
        DispatchQueue.main.async { onCompleteOnMain(false) }
        return
      }

      setCbFn(
        validCtx,
        { cbCtx in
          guard let raw = cbCtx else { return }
          let hub = Unmanaged<IosPipHub>.fromOpaque(raw).takeUnretainedValue()
          hub.scheduleRenderFrame()
        },
        Unmanaged.passUnretained(self).toOpaque()
      )

      // Restore video track & apply safe hwdec now that the old GL renderer is gone.
      self.setMpvStringProperty(handlePtr, name: "hwdec", value: hwdec)
      self.setMpvStringProperty(handlePtr, name: "vid", value: "auto")
      self.scheduleRenderFrame()

      DispatchQueue.main.async {
        onCompleteOnMain(true)
      }
    }
  }

  private func startPip(
    mpvHandleValue: Int64,
    aspectWidth: Int,
    aspectHeight: Int,
    isPlaying: Bool,
    isLive: Bool,
    hwdec: String,
    result: @escaping FlutterResult
  ) {
    guard AVPictureInPictureController.isPictureInPictureSupported() else {
      result(false)
      return
    }
    guard mpvHandleValue != 0,
      let handlePtr = OpaquePointer(bitPattern: Int(mpvHandleValue)),
      resolveMpvSymbols()
    else {
      result(false)
      return
    }
    guard let (window, rootView) = IosPipHub.activeWindowAndRootView() else {
      result(false)
      return
    }

    // Tear down any previous session before starting PiP.
    cleanupPipResources(emitStoppedEvent: false)

    beginPipStartBackgroundTask()

    activeSessionToken += 1
    let token = activeSessionToken
    isPlayingState = isPlaying
    isLiveState = isLive
    restoringUI = false
    lastStartFailedBecauseContextBusy = false
    pendingStartResult = result

    ensurePlaybackAudioSession()

    let (w, h) = computeRenderDimensions(aspectW: aspectWidth, aspectH: aspectHeight)
    guard let pool = createPixelBufferPool(width: w, height: h) else {
      pendingStartResult = nil
      endPipStartBackgroundTask()
      result(false)
      return
    }

    let videoView = SampleBufferVideoView(
      frame: IosPipHub.inlineVideoFrame(
        for: rootView,
        aspectWidth: aspectWidth,
        aspectHeight: aspectHeight
      )
    )
    videoView.autoresizingMask = [.flexibleWidth, .flexibleBottomMargin]
    IosPipHub.insertBehindRootView(videoView, in: window, rootView: rootView)
    videoView.layoutIfNeeded()

    let contentSource = AVPictureInPictureController.ContentSource(
      sampleBufferDisplayLayer: videoView.sampleBufferDisplayLayer,
      playbackDelegate: self
    )
    let controller = AVPictureInPictureController(contentSource: contentSource)
    controller.delegate = self
    controller.canStartPictureInPictureAutomaticallyFromInline = false

    stateLock.lock()
    isShuttingDown = false
    renderInFlight = false
    needsAnotherRender = false
    renderedFrameCount = 0
    hasEnqueuedFirstFrame = false
    renderWidth = w
    renderHeight = h
    pixelBufferPool = pool
    activeMpvHandle = handlePtr
    hostView = videoView
    displayLayer = videoView.sampleBufferDisplayLayer
    pipController = controller
    stateLock.unlock()

    // Create libmpv software render context on a background queue with brief
    // retries so media_kit_video's TextureHW disposal finishes cleanly first.
    createAndAttachMpvRenderContext(handlePtr: handlePtr, token: token, hwdec: hwdec) {
      [weak self] success in
      guard let self = self, self.activeSessionToken == token else { return }
      if success {
        self.pollUntilPipPossible(token: token, deadline: Date().addingTimeInterval(4.5))
      } else {
        self.finishPendingStart(success: false)
        self.cleanupPipResources(emitStoppedEvent: false)
      }
    }
  }

  private func pollUntilPipPossible(token: Int, deadline: Date) {
    pipPossibleTimer?.invalidate()
    pipPossibleTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) {
      [weak self] timer in
      guard let self = self else {
        timer.invalidate()
        return
      }
      if self.activeSessionToken != token || self.isShuttingDown {
        timer.invalidate()
        self.finishPendingStart(success: false)
        return
      }
      self.stateLock.lock()
      let hasFrame = self.hasEnqueuedFirstFrame
      self.stateLock.unlock()

      if hasFrame, let controller = self.pipController,
        controller.isPictureInPicturePossible
      {
        timer.invalidate()
        self.pipPossibleTimer = nil
        controller.startPictureInPicture()
        self.finishPendingStart(success: true)
        return
      }
      if Date() >= deadline {
        timer.invalidate()
        self.pipPossibleTimer = nil
        self.finishPendingStart(success: false)
        self.cleanupPipResources(emitStoppedEvent: false)
      }
    }
  }

  private func beginPipStartBackgroundTask() {
    endPipStartBackgroundTask()
    pipStartBgTaskId = UIApplication.shared.beginBackgroundTask(withName: "IosPipStart") { [weak self] in
      DispatchQueue.main.async {
        self?.endPipStartBackgroundTask()
      }
    }
  }

  private func endPipStartBackgroundTask() {
    if pipStartBgTaskId != .invalid {
      let id = pipStartBgTaskId
      pipStartBgTaskId = .invalid
      UIApplication.shared.endBackgroundTask(id)
    }
  }

  private func finishPendingStart(success: Bool) {
    endPipStartBackgroundTask()
    guard let pending = pendingStartResult else { return }
    pendingStartResult = nil
    pending(success)
  }

  private func scheduleRenderFrame() {
    stateLock.lock()
    if isShuttingDown || renderContext == nil {
      stateLock.unlock()
      return
    }
    if renderInFlight {
      needsAnotherRender = true
      stateLock.unlock()
      return
    }
    renderInFlight = true
    needsAnotherRender = false
    stateLock.unlock()

    renderQueue.async { [weak self] in
      self?.renderOneFrame()
    }
  }

  private func renderOneFrame() {
    defer {
      stateLock.lock()
      let again = !isShuttingDown && renderContext != nil && needsAnotherRender
      if again {
        renderInFlight = true
        needsAnotherRender = false
        stateLock.unlock()
        renderQueue.async { [weak self] in
          self?.renderOneFrame()
        }
      } else {
        renderInFlight = false
        stateLock.unlock()
      }
    }

    stateLock.lock()
    let shuttingDown = isShuttingDown
    let ctx = renderContext
    let pool = pixelBufferPool
    let w = renderWidth
    let h = renderHeight
    let layer = displayLayer
    stateLock.unlock()

    guard !shuttingDown, let ctx = ctx, let pool = pool,
      let layer = layer, let renderFn = mpvRenderFn
    else { return }

    var pixelBufferOut: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBufferOut)
      == kCVReturnSuccess,
      let pixelBuffer = pixelBufferOut
    else { return }

    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    let baseAddr = CVPixelBufferGetBaseAddress(pixelBuffer)
    var stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
    var swSize: [Int32] = [w, h]
    var rc: Int32 = -1
    var nonZeroRgb = 0
    var samplePixel: UInt32 = 0
    if let baseAddr = baseAddr {
      let formatCStr = strdup("bgr0")
      rc = swSize.withUnsafeMutableBufferPointer { sizePtr in
        withUnsafeMutablePointer(to: &stride) { stridePtr in
          var paramWords = IosPipHub.packMpvRenderParams([
            (
              IosPipHub.paramSwSize,
              sizePtr.baseAddress.map { UnsafeMutableRawPointer($0) }
            ),
            (
              IosPipHub.paramSwFormat,
              formatCStr.map { UnsafeMutableRawPointer($0) }
            ),
            (IosPipHub.paramSwStride, UnsafeMutableRawPointer(stridePtr)),
            (IosPipHub.paramSwPointer, baseAddr),
          ])
          return paramWords.withUnsafeMutableBytes { pBuf in
            renderFn(ctx, pBuf.baseAddress)
          }
        }
      }
      free(formatCStr)
      if rc >= 0 {
        // libmpv "bgr0" leaves byte 3 uninitialized/zero; force opaque alpha
        // for kCVPixelFormatType_32BGRA so AVSampleBufferDisplayLayer doesn't
        // composite as 100% transparent over black.
        let rowCount = Int(h)
        let colCount = Int(w)
        for y in 0..<rowCount {
          let rowPtr = baseAddr.advanced(by: y * stride).assumingMemoryBound(
            to: UInt32.self)
          for x in 0..<colCount {
            let px = rowPtr[x] | 0xFF00_0000
            rowPtr[x] = px
            if (px & 0x00FF_FFFF) != 0 {
              nonZeroRgb += 1
              if samplePixel == 0 {
                samplePixel = px
              }
            }
          }
        }
      }
    }
    CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

    guard rc >= 0 else { return }

    CVBufferSetAttachment(
      pixelBuffer,
      kCVImageBufferColorPrimariesKey,
      kCVImageBufferColorPrimaries_ITU_R_709_2,
      .shouldPropagate
    )
    CVBufferSetAttachment(
      pixelBuffer,
      kCVImageBufferTransferFunctionKey,
      kCVImageBufferTransferFunction_ITU_R_709_2,
      .shouldPropagate
    )

    var formatDesc: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(
      allocator: kCFAllocatorDefault,
      imageBuffer: pixelBuffer,
      formatDescriptionOut: &formatDesc
    ) == noErr, let validDesc = formatDesc else { return }

    let pts = layer.controlTimebase.map { CMTimebaseGetTime($0) }
      ?? CMClockGetTime(CMClockGetHostTimeClock())
    var timing = CMSampleTimingInfo(
      duration: .invalid,
      presentationTimeStamp: pts,
      decodeTimeStamp: .invalid
    )
    var sampleBufferOut: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(
      allocator: kCFAllocatorDefault,
      imageBuffer: pixelBuffer,
      formatDescription: validDesc,
      sampleTiming: &timing,
      sampleBufferOut: &sampleBufferOut
    ) == noErr, let sampleBuffer = sampleBufferOut else { return }

    if let attachments = CMSampleBufferGetSampleAttachmentsArray(
      sampleBuffer, createIfNecessary: true) as? [NSMutableDictionary],
      let first = attachments.first
    {
      first[kCMSampleAttachmentKey_DisplayImmediately as NSString] = kCFBooleanTrue
    }

    if layer.status == .failed || layer.requiresFlushToResumeDecoding {
      layer.flush()
    }
    if layer.isReadyForMoreMediaData {
      layer.enqueue(sampleBuffer)
      stateLock.lock()
      renderedFrameCount += 1
      let frameNum = renderedFrameCount
      hasEnqueuedFirstFrame = true
      stateLock.unlock()
      if frameNum <= 3 {
        NSLog(
          "IosPipHub frame #\(frameNum) rc=\(rc) \(w)x\(h) nonZeroRgb=\(nonZeroRgb) sample=0x\(String(samplePixel, radix: 16)) status=\(layer.status.rawValue)"
        )
      }
    }
  }

  private func stopPip(userRequested: Bool) {
    pipPossibleTimer?.invalidate()
    pipPossibleTimer = nil
    finishPendingStart(success: false)
    if let controller = pipController, controller.isPictureInPictureActive {
      if userRequested {
        restoringUI = true
      }
      controller.stopPictureInPicture()
    } else {
      cleanupPipResources(emitStoppedEvent: true)
    }
  }

  private func cleanupPipResources(emitStoppedEvent: Bool) {
    assert(Thread.isMainThread)
    pipPossibleTimer?.invalidate()
    pipPossibleTimer = nil
    finishPendingStart(success: false)

    stateLock.lock()
    isShuttingDown = true
    needsAnotherRender = false
    let ctx = renderContext
    renderContext = nil
    let mpvH = activeMpvHandle
    activeMpvHandle = nil
    pixelBufferPool = nil
    let view = hostView
    hostView = nil
    displayLayer = nil
    let controller = pipController
    pipController = nil
    stateLock.unlock()

    controller?.delegate = nil

    if let ctx = ctx {
      mpvSetUpdateCallbackFn?(ctx, nil, nil)
      renderQueue.sync {
        // Drain any in-flight render call before freeing render context.
      }
      if let mpvH = mpvH {
        // Flush video pipeline while keeping audio running so the returning
        // TextureHW render context cleanly receives fresh frames after create.
        setMpvStringProperty(mpvH, name: "vid", value: "no")
      }
      mpvFreeFn?(ctx)
    }

    view?.sampleBufferDisplayLayer.flushAndRemoveImage()
    view?.removeFromSuperview()

    if emitStoppedEvent {
      eventSink?(false)
    }
  }

  private func ensurePlaybackAudioSession() {
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .moviePlayback)
      try session.setActive(true)
    } catch {
      NSLog("IosPipHub audio session setup failed: \(error)")
    }
  }

  private func registerRemoteCommandsIfNeeded() {
    if remoteCommandsRegistered { return }
    remoteCommandsRegistered = true
    UIApplication.shared.beginReceivingRemoteControlEvents()
    let center = MPRemoteCommandCenter.shared()

    center.playCommand.isEnabled = true
    playCommandTarget = center.playCommand.addTarget { [weak self] _ in
      guard let self = self else { return .commandFailed }
      self.isPlayingState = true
      self.methodChannel?.invokeMethod("onPipSetPlaying", arguments: ["playing": true])
      self.pipController?.invalidatePlaybackState()
      self.refreshNowPlayingRateOnMain()
      return .success
    }

    center.pauseCommand.isEnabled = true
    pauseCommandTarget = center.pauseCommand.addTarget { [weak self] _ in
      guard let self = self else { return .commandFailed }
      self.isPlayingState = false
      self.methodChannel?.invokeMethod("onPipSetPlaying", arguments: ["playing": false])
      self.pipController?.invalidatePlaybackState()
      self.refreshNowPlayingRateOnMain()
      return .success
    }

    center.togglePlayPauseCommand.isEnabled = true
    togglePlayPauseCommandTarget = center.togglePlayPauseCommand.addTarget { [weak self] _ in
      guard let self = self else { return .commandFailed }
      let nextPlaying = !self.isPlayingState
      self.isPlayingState = nextPlaying
      self.methodChannel?.invokeMethod("onPipSetPlaying", arguments: ["playing": nextPlaying])
      self.pipController?.invalidatePlaybackState()
      self.refreshNowPlayingRateOnMain()
      return .success
    }

    center.skipBackwardCommand.preferredIntervals = [10]
    center.skipBackwardCommand.isEnabled = !isLiveState
    skipBackwardCommandTarget = center.skipBackwardCommand.addTarget { [weak self] event in
      guard let self = self, !self.isLiveState else { return .commandFailed }
      let delta = Int(((event as? MPSkipIntervalCommandEvent)?.interval ?? 10.0).rounded())
      self.methodChannel?.invokeMethod(
        "onPipSkipByInterval",
        arguments: ["deltaSeconds": -max(1, delta)]
      )
      return .success
    }

    center.skipForwardCommand.preferredIntervals = [30]
    center.skipForwardCommand.isEnabled = !isLiveState
    skipForwardCommandTarget = center.skipForwardCommand.addTarget { [weak self] event in
      guard let self = self, !self.isLiveState else { return .commandFailed }
      let delta = Int(((event as? MPSkipIntervalCommandEvent)?.interval ?? 30.0).rounded())
      self.methodChannel?.invokeMethod(
        "onPipSkipByInterval",
        arguments: ["deltaSeconds": max(1, delta)]
      )
      return .success
    }
  }

  private func unregisterRemoteCommands() {
    if !remoteCommandsRegistered { return }
    remoteCommandsRegistered = false
    let center = MPRemoteCommandCenter.shared()
    if let t = playCommandTarget {
      center.playCommand.removeTarget(t)
      playCommandTarget = nil
    }
    if let t = pauseCommandTarget {
      center.pauseCommand.removeTarget(t)
      pauseCommandTarget = nil
    }
    if let t = togglePlayPauseCommandTarget {
      center.togglePlayPauseCommand.removeTarget(t)
      togglePlayPauseCommandTarget = nil
    }
    if let t = skipBackwardCommandTarget {
      center.skipBackwardCommand.removeTarget(t)
      skipBackwardCommandTarget = nil
    }
    if let t = skipForwardCommandTarget {
      center.skipForwardCommand.removeTarget(t)
      skipForwardCommandTarget = nil
    }
    center.playCommand.isEnabled = false
    center.pauseCommand.isEnabled = false
    center.togglePlayPauseCommand.isEnabled = false
    center.skipBackwardCommand.isEnabled = false
    center.skipForwardCommand.isEnabled = false
    UIApplication.shared.endReceivingRemoteControlEvents()
  }

  private func applyNowPlayingDictionaryOnMain() {
    let resolvedTitle = nowPlayingTitle.isEmpty ? "torne mobile HB" : nowPlayingTitle
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: resolvedTitle,
      MPNowPlayingInfoPropertyIsLiveStream: isLiveState,
      MPNowPlayingInfoPropertyPlaybackRate: isPlayingState ? 1.0 : 0.0,
    ]
    if !nowPlayingSubtitle.isEmpty {
      info[MPMediaItemPropertyArtist] = nowPlayingSubtitle
    }
    if !isLiveState, let dur = nowPlayingDuration, dur.isFinite, dur > 0 {
      info[MPMediaItemPropertyPlaybackDuration] = dur
      let elapsed = max(0.0, min(dur, nowPlayingElapsed ?? 0.0))
      info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
    }
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = info
    if #available(iOS 13.0, *) {
      center.playbackState = isPlayingState ? .playing : .paused
    }
  }

  private func refreshNowPlayingRateOnMain() {
    guard remoteCommandsRegistered else { return }
    let commandCenter = MPRemoteCommandCenter.shared()
    commandCenter.skipBackwardCommand.isEnabled = !isLiveState
    commandCenter.skipForwardCommand.isEnabled = !isLiveState
    applyNowPlayingDictionaryOnMain()
  }

  private func updateNowPlayingOnMain(
    title: String,
    subtitle: String,
    isPlaying: Bool,
    isLive: Bool,
    durationSeconds: Double?,
    elapsedSeconds: Double?
  ) {
    ensurePlaybackAudioSession()
    nowPlayingTitle = title
    nowPlayingSubtitle = subtitle
    isPlayingState = isPlaying
    isLiveState = isLive
    nowPlayingDuration = durationSeconds
    nowPlayingElapsed = elapsedSeconds
    registerRemoteCommandsIfNeeded()
    let commandCenter = MPRemoteCommandCenter.shared()
    commandCenter.skipBackwardCommand.isEnabled = !isLive
    commandCenter.skipForwardCommand.isEnabled = !isLive
    applyNowPlayingDictionaryOnMain()
    pipController?.invalidatePlaybackState()
  }

  private func clearNowPlayingOnMain() {
    nowPlayingTitle = ""
    nowPlayingSubtitle = ""
    nowPlayingDuration = nil
    nowPlayingElapsed = nil
    let infoCenter = MPNowPlayingInfoCenter.default()
    infoCenter.nowPlayingInfo = nil
    if #available(iOS 13.0, *) {
      infoCenter.playbackState = .stopped
    }
    unregisterRemoteCommands()
  }

  private func beginPipCloseBackgroundTask() {
    endPipCloseBackgroundTask()
    pipCloseBgTaskId = UIApplication.shared.beginBackgroundTask(withName: "IosPipCloseRelease") {
      [weak self] in
      DispatchQueue.main.async {
        self?.endPipCloseBackgroundTask()
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
      self?.endPipCloseBackgroundTask()
    }
  }

  private func endPipCloseBackgroundTask() {
    if pipCloseBgTaskId != .invalid {
      let id = pipCloseBgTaskId
      pipCloseBgTaskId = .invalid
      UIApplication.shared.endBackgroundTask(id)
    }
  }

  // MARK: - AVPictureInPictureControllerDelegate

  func pictureInPictureControllerDidStartPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    eventSink?(true)
    pictureInPictureController.invalidatePlaybackState()
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error
  ) {
    NSLog("IosPipHub failed to start PiP: \(error)")
    finishPendingStart(success: false)
    cleanupPipResources(emitStoppedEvent: true)
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler:
      @escaping (Bool) -> Void
  ) {
    restoringUI = true
    completionHandler(true)
  }

  func pictureInPictureControllerDidStopPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    let wasRestoring = restoringUI
    restoringUI = false
    let shouldReleaseInBackground =
      !wasRestoring && UIApplication.shared.applicationState != .active
    if shouldReleaseInBackground {
      beginPipCloseBackgroundTask()
      cleanupPipResources(emitStoppedEvent: false)
      methodChannel?.invokeMethod("onPipClosedInBackground", arguments: nil) { [weak self] _ in
        DispatchQueue.main.async {
          self?.endPipCloseBackgroundTask()
        }
      }
    } else {
      cleanupPipResources(emitStoppedEvent: false)
    }
    eventSink?(false)
  }

  // MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    setPlaying playing: Bool
  ) {
    isPlayingState = playing
    methodChannel?.invokeMethod("onPipSetPlaying", arguments: ["playing": playing])
    pictureInPictureController.invalidatePlaybackState()
  }

  func pictureInPictureControllerTimeRangeForPlayback(
    _ pictureInPictureController: AVPictureInPictureController
  ) -> CMTimeRange {
    CMTimeRange(start: .zero, duration: .positiveInfinity)
  }

  func pictureInPictureControllerIsPlaybackPaused(
    _ pictureInPictureController: AVPictureInPictureController
  ) -> Bool {
    !isPlayingState
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    didTransitionToRenderSize newRenderSize: CMVideoDimensions
  ) {
    // No-op: software render size stays crisp at initial 16:9 pool size.
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    skipByInterval interval: CMTime,
    completion completionHandler: @escaping () -> Void
  ) {
    let seconds = Int(interval.seconds.rounded())
    if seconds != 0 {
      methodChannel?.invokeMethod(
        "onPipSkipByInterval", arguments: ["deltaSeconds": seconds])
    }
    completionHandler()
  }
}

final class LocalNotificationHub: NSObject, UNUserNotificationCenterDelegate {
  static let shared = LocalNotificationHub()

  private static let categoryId = "TMHB_BG_SESSION"
  private static let stopActionId = "STOP_SESSION"
  private static let activeNotificationId = "tmhb_bg_session"
  private static let releasedNotificationId = "tmhb_bg_released"
  private static let stepNotificationPrefix = "tmhb_bg_session_step_"
  private static let maxStepCount = 60

  private var methodChannel: FlutterMethodChannel?
  private var graceTaskId: UIBackgroundTaskIdentifier = .invalid
  private var categoryRegistered = false

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/local_notifications",
      binaryMessenger: messenger
    )
    methodChannel = channel
    UNUserNotificationCenter.current().delegate = self
    registerCategoryIfNeeded()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
    }
  }

  private func registerCategoryIfNeeded() {
    if categoryRegistered { return }
    categoryRegistered = true
    let stopAction = UNNotificationAction(
      identifier: LocalNotificationHub.stopActionId,
      title: "視聴を終了（nasne 解放）",
      options: [.destructive]
    )
    let category = UNNotificationCategory(
      identifier: LocalNotificationHub.categoryId,
      actions: [stopAction],
      intentIdentifiers: [],
      options: []
    )
    UNUserNotificationCenter.current().setNotificationCategories([category])
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "requestPermission":
      registerCategoryIfNeeded()
      UNUserNotificationCenter.current().requestAuthorization(
        options: [.alert, .sound]
      ) { granted, _ in
        DispatchQueue.main.async {
          result(granted)
        }
      }
    case "showBackgroundSessionNotification":
      let args = call.arguments as? [String: Any] ?? [:]
      let title = (args["title"] as? String) ?? "torne mobile HB"
      let body = (args["body"] as? String) ?? "バックグラウンドで一時停止中です"
      let releaseMinutes = (args["releaseMinutes"] as? NSNumber)?.intValue ?? 0
      let countdownUpdates = (args["countdownUpdates"] as? [[String: Any]]) ?? []
      let releasedTitle = (args["releasedTitle"] as? String) ?? "nasne の接続を解放しました"
      let releasedBody = (args["releasedBody"] as? String) ??
        "バックグラウンド一時停止が続いたため視聴を終了しました"
      scheduleBackgroundNotifications(
        title: title,
        body: body,
        releaseMinutes: releaseMinutes,
        countdownUpdates: countdownUpdates,
        releasedTitle: releasedTitle,
        releasedBody: releasedBody
      )
      result(nil)
    case "cancelBackgroundSessionNotifications":
      cancelAllSessionNotifications()
      result(nil)
    case "beginBackgroundGraceTask":
      beginGraceTask()
      result(nil)
    case "endBackgroundGraceTask":
      endGraceTask()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func scheduleBackgroundNotifications(
    title: String,
    body: String,
    releaseMinutes: Int,
    countdownUpdates: [[String: Any]],
    releasedTitle: String,
    releasedBody: String
  ) {
    cancelAllSessionNotifications()
    let center = UNUserNotificationCenter.current()

    let activeContent = UNMutableNotificationContent()
    activeContent.title = title
    activeContent.body = body
    activeContent.categoryIdentifier = LocalNotificationHub.categoryId
    activeContent.threadIdentifier = LocalNotificationHub.activeNotificationId
    let activeTrigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.5, repeats: false)
    let activeReq = UNNotificationRequest(
      identifier: LocalNotificationHub.activeNotificationId,
      content: activeContent,
      trigger: activeTrigger
    )
    center.add(activeReq)

    for (idx, step) in countdownUpdates.prefix(LocalNotificationHub.maxStepCount).enumerated() {
      let delaySeconds = (step["delaySeconds"] as? NSNumber)?.doubleValue ?? 0
      guard delaySeconds >= 1 else { continue }
      let stepTitle = (step["title"] as? String) ?? title
      let stepBody = (step["body"] as? String) ?? body
      let stepContent = UNMutableNotificationContent()
      stepContent.title = stepTitle
      stepContent.body = stepBody
      stepContent.sound = nil
      stepContent.categoryIdentifier = LocalNotificationHub.categoryId
      stepContent.threadIdentifier = LocalNotificationHub.activeNotificationId
      if #available(iOS 15.0, *) {
        stepContent.interruptionLevel = .passive
      }
      let stepTrigger = UNTimeIntervalNotificationTrigger(
        timeInterval: delaySeconds,
        repeats: false
      )
      let stepReq = UNNotificationRequest(
        identifier: "\(LocalNotificationHub.stepNotificationPrefix)\(idx)",
        content: stepContent,
        trigger: stepTrigger
      )
      center.add(stepReq)
    }

    if releaseMinutes > 0 {
      let releasedContent = UNMutableNotificationContent()
      releasedContent.title = releasedTitle
      releasedContent.body = releasedBody
      releasedContent.threadIdentifier = LocalNotificationHub.activeNotificationId
      let releasedTrigger = UNTimeIntervalNotificationTrigger(
        timeInterval: TimeInterval(releaseMinutes * 60),
        repeats: false
      )
      let releasedReq = UNNotificationRequest(
        identifier: LocalNotificationHub.releasedNotificationId,
        content: releasedContent,
        trigger: releasedTrigger
      )
      center.add(releasedReq)
    }
  }

  private func cancelAllSessionNotifications() {
    var ids = [
      LocalNotificationHub.activeNotificationId,
      LocalNotificationHub.releasedNotificationId,
    ]
    for idx in 0..<LocalNotificationHub.maxStepCount {
      ids.append("\(LocalNotificationHub.stepNotificationPrefix)\(idx)")
    }
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: ids)
    center.removeDeliveredNotifications(withIdentifiers: ids)
  }

  private func beginGraceTask() {
    endGraceTask()
    graceTaskId = UIApplication.shared.beginBackgroundTask(withName: "TmhbBgIdleGrace") { [weak self] in
      DispatchQueue.main.async {
        self?.endGraceTask()
      }
    }
  }

  private func endGraceTask() {
    if graceTaskId != .invalid {
      let id = graceTaskId
      graceTaskId = .invalid
      UIApplication.shared.endBackgroundTask(id)
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(iOS 14.0, *) {
      completionHandler([.banner, .list])
    } else {
      completionHandler([.alert])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if response.actionIdentifier == LocalNotificationHub.stopActionId {
      DispatchQueue.main.async { [weak self] in
        guard let self = self else {
          completionHandler()
          return
        }
        self.beginGraceTask()
        self.methodChannel?.invokeMethod("onBackgroundStopRequested", arguments: nil) {
          [weak self] _ in
          DispatchQueue.main.async {
            self?.endGraceTask()
            completionHandler()
          }
        }
      }
      return
    }
    completionHandler()
  }
}

/// Native app icon channel (plan 173 + Katte-ban default): applies
/// the selected app icon via `UIApplication.setAlternateIconName`.
/// The Katte-ban gray icon is the primary icon (`name = nil`).
final class AppIconHub {
  static let shared = AppIconHub()

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/app_icon", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setIcon":
        guard let icon = call.arguments as? String,
          UIApplication.shared.supportsAlternateIcons
        else {
          result(false)
          return
        }
        let name: String?
        switch icon {
        case "katte": name = nil
        case "new": name = "AppIconNew"
        case "illustration": name = "AppIconIllustration"
        case "legacy": name = "AppIconLegacy"
        default:
          result(false)
          return
        }
        UIApplication.shared.setAlternateIconName(name) { error in
          result(error == nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

// MARK: - Native iOS 26+ Liquid Glass 6-Tab Floating Bar (Approach C)

/// PlatformView factory bridging Apple's native iOS 26+ `UIGlassEffect`
/// (`UIVisualEffectView` + `UICornerConfiguration.capsule()`) into Flutter
/// while preserving all six destinations, rapid 5-tap reselect gestures,
/// and direct horizontal finger-slide tab scrubbing with clear-glass loupe.
final class IosLiquidGlassNavBarFactory: NSObject, FlutterPlatformViewFactory {
  static let viewType = "com.markun.tmhb/ios_liquid_glass_nav_bar"

  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    IosLiquidGlassNavBarPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args as? [String: Any] ?? [:],
      messenger: messenger
    )
  }
}

private struct IosLiquidGlassTabSpec {
  let label: String
  let symbol: String
  let selectedSymbol: String
}

private final class IosLiquidGlassNavBarPlatformView: NSObject, FlutterPlatformView {
  private let hostView: IosLiquidGlassBarHostView
  private let channel: FlutterMethodChannel

  init(
    frame: CGRect,
    viewId: Int64,
    arguments: [String: Any],
    messenger: FlutterBinaryMessenger
  ) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/ios_liquid_glass_nav_bar_\(viewId)",
      binaryMessenger: messenger
    )
    self.channel = channel
    self.hostView = IosLiquidGlassBarHostView(frame: frame)
    super.init()

    self.hostView.onSelectIndex = { [weak channel] idx in
      channel?.invokeMethod("onTabSelected", arguments: idx)
    }
    self.hostView.applyArguments(arguments, animated: false)

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "updateState":
        let args = call.arguments as? [String: Any] ?? [:]
        self.hostView.applyArguments(args, animated: true)
        result(true)
      case "isNativeLiquidGlassActive":
        result(self.hostView.isNativeLiquidGlassActive)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView {
    hostView
  }
}

private final class IosLiquidGlassItemCell: UIView {
  let iconView = UIImageView()
  let titleLabel = UILabel()

  private let spec: IosLiquidGlassTabSpec
  private let isActiveStyle: Bool

  init(spec: IosLiquidGlassTabSpec, isActiveStyle: Bool) {
    self.spec = spec
    self.isActiveStyle = isActiveStyle
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    backgroundColor = .clear
    isOpaque = false

    iconView.contentMode = .scaleAspectFit
    iconView.translatesAutoresizingMaskIntoConstraints = false

    titleLabel.text = spec.label
    titleLabel.font = .systemFont(
      ofSize: 9.5,
      weight: isActiveStyle ? .bold : .medium
    )
    titleLabel.textAlignment = .center
    titleLabel.numberOfLines = 1
    titleLabel.adjustsFontSizeToFitWidth = true
    titleLabel.minimumScaleFactor = 0.72
    titleLabel.translatesAutoresizingMaskIntoConstraints = false

    addSubview(iconView)
    addSubview(titleLabel)

    NSLayoutConstraint.activate([
      iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
      iconView.topAnchor.constraint(equalTo: topAnchor, constant: 10.0),
      iconView.widthAnchor.constraint(equalToConstant: 23.0),
      iconView.heightAnchor.constraint(equalToConstant: 22.0),

      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2.0),
      titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2.0),
      titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 3.0),
      titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -5.0),
    ])

    let symbolName = isActiveStyle ? spec.selectedSymbol : spec.symbol
    let weight: UIImage.SymbolWeight = isActiveStyle ? .semibold : .medium
    let config = UIImage.SymbolConfiguration(pointSize: 18.0, weight: weight)
    iconView.image = UIImage(systemName: symbolName, withConfiguration: config)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func applyColor(_ color: UIColor) {
    iconView.tintColor = color
    titleLabel.textColor = color
  }
}

/// Weak proxy preventing CADisplayLink <-> UIView retain cycles.
private final class IosLiquidGlassDisplayLinkProxy: NSObject {
  weak var target: IosLiquidGlassBarHostView?
  init(target: IosLiquidGlassBarHostView) {
    self.target = target
  }
  @objc func tick(_ link: CADisplayLink) {
    target?.stepPhysics(link)
  }
}

private final class IosLiquidGlassBarHostView: UIView {
  static let horizontalMargin: CGFloat = 12.0
  static let innerHorizontalPadding: CGFloat = 5.0
  static let capsuleHeight: CGFloat = 62.0
  static let topClearance: CGFloat = 14.0
  static let dragThreshold: CGFloat = 7.0

  // Spring tuned to match Apple Music iOS 27 tab-bar loupe flight:
  // brisk arrival (~200ms) with subtle fluid overshoot and clean settle (~320ms).
  private static let springStiffness: CGFloat = 390.0
  private static let springDamping: CGFloat = 27.0 // zeta ≈ 0.68

  var onSelectIndex: ((Int) -> Void)?
  private(set) var isNativeLiquidGlassActive: Bool = false

  private let capsuleEffectView: UIVisualEffectView
  private let restingPillView = UIView()
  private let inactiveItemsRow = UIView()
  private let inactiveMaskLayer = CAShapeLayer()
  private let activeMaskContainer = UIView()
  private let activeItemsRow = UIView()
  private let loupeEffectView: UIVisualEffectView
  private var inactiveCells: [IosLiquidGlassItemCell] = []
  private var activeCells: [IosLiquidGlassItemCell] = []

  private var specs: [IosLiquidGlassTabSpec] = [
    IosLiquidGlassTabSpec(label: "ホーム", symbol: "house", selectedSymbol: "house.fill"),
    IosLiquidGlassTabSpec(label: "TV視聴", symbol: "tv", selectedSymbol: "tv.fill"),
    IosLiquidGlassTabSpec(label: "予約", symbol: "calendar", selectedSymbol: "calendar"),
    IosLiquidGlassTabSpec(label: "録画済み", symbol: "play.square.stack", selectedSymbol: "play.square.stack.fill"),
    IosLiquidGlassTabSpec(label: "番組表", symbol: "rectangle.split.3x1", selectedSymbol: "rectangle.split.3x1.fill"),
    IosLiquidGlassTabSpec(label: "設定", symbol: "gearshape", selectedSymbol: "gearshape.fill"),
  ]

  private var selectedIndex: Int = 0
  private var isDarkMode: Bool = false
  private var isTorneStyle: Bool = false
  private var bottomMargin: CGFloat = 12.0

  // 120fps physics state (synchronized across pill, blue mask & clear-glass loupe)
  private var displayLink: CADisplayLink?
  private var lastTickTimestamp: CFTimeInterval = 0.0
  private var pillPos: CGFloat = 0.0
  private var pillVel: CGFloat = 0.0
  private var targetPos: CGFloat = 0.0
  private var loupeAmount: CGFloat = 0.0
  private var loupeTarget: CGFloat = 0.0
  private var loupeHoldUntil: CFTimeInterval = 0.0
  private var pulseBump: CGFloat = 0.0
  private var capsuleNudgeX: CGFloat = 0.0

  // Direct touch / horizontal drag tracking
  private var touchDownInCapsule: CGPoint = .zero
  private var lastTouchXInCapsule: CGFloat = 0.0
  private var lastTouchTimestamp: TimeInterval = 0.0
  private var dragVelocityIndexPerSec: CGFloat = 0.0
  private var isDragging: Bool = false
  private var isPressing: Bool = false
  private var pressedTabIndex: Int = 0
  private var lastHoveredDragIndex: Int = 0
  private var grabOffsetIndex: CGFloat = 0.0
  private let selectionFeedback = UISelectionFeedbackGenerator()

  override init(frame: CGRect) {
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      let regularGlass = UIGlassEffect(style: .regular)
      regularGlass.isInteractive = true
      self.capsuleEffectView = UIVisualEffectView(effect: regularGlass)

      let clearGlass = UIGlassEffect(style: .clear)
      clearGlass.isInteractive = true
      self.loupeEffectView = UIVisualEffectView(effect: clearGlass)
      self.isNativeLiquidGlassActive = true
    } else {
      self.capsuleEffectView = UIVisualEffectView(
        effect: UIBlurEffect(style: .systemChromeMaterial)
      )
      self.loupeEffectView = UIVisualEffectView(
        effect: UIBlurEffect(style: .systemUltraThinMaterial)
      )
      self.isNativeLiquidGlassActive = false
    }
    #else
    self.capsuleEffectView = UIVisualEffectView(
      effect: UIBlurEffect(style: .systemChromeMaterial)
    )
    self.loupeEffectView = UIVisualEffectView(
      effect: UIBlurEffect(style: .systemUltraThinMaterial)
    )
    self.isNativeLiquidGlassActive = false
    #endif

    super.init(frame: frame)

    backgroundColor = .clear
    isOpaque = false
    clipsToBounds = false
    isMultipleTouchEnabled = false

    capsuleEffectView.backgroundColor = .clear
    capsuleEffectView.isOpaque = false
    capsuleEffectView.isUserInteractionEnabled = false
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      capsuleEffectView.cornerConfiguration = .capsule()
    } else {
      capsuleEffectView.clipsToBounds = true
    }
    #else
    capsuleEffectView.clipsToBounds = true
    #endif

    restingPillView.isUserInteractionEnabled = false
    restingPillView.isOpaque = false
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      restingPillView.cornerConfiguration = .capsule()
    }
    #endif

    inactiveItemsRow.backgroundColor = .clear
    inactiveItemsRow.isOpaque = false
    inactiveItemsRow.isUserInteractionEnabled = false
    inactiveMaskLayer.fillRule = .evenOdd
    inactiveItemsRow.layer.mask = inactiveMaskLayer

    activeMaskContainer.backgroundColor = .clear
    activeMaskContainer.isOpaque = false
    activeMaskContainer.isUserInteractionEnabled = false
    activeMaskContainer.clipsToBounds = true
    activeMaskContainer.layer.cornerCurve = .continuous

    activeItemsRow.backgroundColor = .clear
    activeItemsRow.isOpaque = false
    activeItemsRow.isUserInteractionEnabled = false
    activeMaskContainer.addSubview(activeItemsRow)

    loupeEffectView.backgroundColor = .clear
    loupeEffectView.isOpaque = false
    loupeEffectView.isUserInteractionEnabled = false
    loupeEffectView.alpha = 0.0
    loupeEffectView.isHidden = true
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      loupeEffectView.cornerConfiguration = .capsule()
    } else {
      loupeEffectView.clipsToBounds = true
    }
    #else
    loupeEffectView.clipsToBounds = true
    #endif

    addSubview(capsuleEffectView)
    capsuleEffectView.contentView.addSubview(restingPillView)
    capsuleEffectView.contentView.addSubview(inactiveItemsRow)
    capsuleEffectView.contentView.addSubview(activeMaskContainer)
    // Clear-glass optical loupe sits directly above the capsule & masked items
    // so any tap flight or finger drag optically magnifies and refracts the
    // passing icons (lit blue through activeMaskContainer) & scrolling backdrop.
    addSubview(loupeEffectView)

    let link = CADisplayLink(
      target: IosLiquidGlassDisplayLinkProxy(target: self),
      selector: #selector(IosLiquidGlassDisplayLinkProxy.tick(_:))
    )
    link.preferredFrameRateRange = CAFrameRateRange(
      minimum: 60,
      maximum: 120,
      preferred: 120
    )
    link.isPaused = true
    link.add(to: .main, forMode: .common)
    self.displayLink = link

    rebuildCells()
    updateThemeColors()
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    displayLink?.invalidate()
    displayLink = nil
  }

  override func removeFromSuperview() {
    displayLink?.isPaused = true
    super.removeFromSuperview()
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    let expanded = capsuleEffectView.frame.insetBy(dx: -4.0, dy: -6.0)
    return expanded.contains(point) ? self : nil
  }

  private func wakePhysics() {
    guard let link = displayLink else { return }
    if link.isPaused {
      lastTickTimestamp = CACurrentMediaTime()
      link.isPaused = false
    }
  }

  func applyArguments(_ args: [String: Any], animated: Bool) {
    if let rawItems = args["items"] as? [[String: Any]], !rawItems.isEmpty {
      let parsed = rawItems.compactMap { item -> IosLiquidGlassTabSpec? in
        guard let label = item["label"] as? String else { return nil }
        let symbol = (item["symbol"] as? String) ?? "circle"
        let selectedSymbol = (item["selectedSymbol"] as? String) ?? symbol
        return IosLiquidGlassTabSpec(
          label: label,
          symbol: symbol,
          selectedSymbol: selectedSymbol
        )
      }
      if !parsed.isEmpty && (parsed.count != specs.count || zip(parsed, specs).contains { $0.label != $1.label || $0.symbol != $1.symbol }) {
        specs = parsed
        rebuildCells()
      }
    }

    if let dark = args["isDark"] as? Bool {
      isDarkMode = dark
    }
    if let torne = args["torneStyle"] as? Bool {
      isTorneStyle = torne
    }
    if let bm = (args["bottomMargin"] as? NSNumber)?.doubleValue {
      bottomMargin = CGFloat(max(4.0, bm))
    }

    let nextIndex = max(
      0,
      min(
        max(0, specs.count - 1),
        (args["selectedIndex"] as? NSNumber)?.intValue ?? selectedIndex
      )
    )
    let indexChanged = nextIndex != selectedIndex
    selectedIndex = nextIndex

    overrideUserInterfaceStyle = isDarkMode ? .dark : .light
    updateThemeColors()
    setNeedsLayout()

    // Only drive a new flight when changed externally (never interrupt an
    // ongoing native tap flight when Flutter echoes back the same index).
    if indexChanged && !isDragging && !isPressing {
      if animated && !UIAccessibility.isReduceMotionEnabled {
        launchLoupeFlight(to: nextIndex, releaseVelocity: nil)
      } else {
        targetPos = CGFloat(nextIndex)
        pillPos = targetPos
        pillVel = 0.0
        loupeAmount = 0.0
        loupeTarget = 0.0
        applyVisualState()
      }
    } else if !animated && !isDragging && !isPressing {
      targetPos = CGFloat(nextIndex)
      pillPos = targetPos
      pillVel = 0.0
      applyVisualState()
    }
  }

  private func rebuildCells() {
    for c in inactiveCells { c.removeFromSuperview() }
    for c in activeCells { c.removeFromSuperview() }
    inactiveCells = specs.map { IosLiquidGlassItemCell(spec: $0, isActiveStyle: false) }
    activeCells = specs.map { IosLiquidGlassItemCell(spec: $0, isActiveStyle: true) }
    for c in inactiveCells { inactiveItemsRow.addSubview(c) }
    for c in activeCells { activeItemsRow.addSubview(c) }
    updateThemeColors()
    setNeedsLayout()
  }

  private func updateThemeColors() {
    // Clean, subtle resting pill matching Apple Music iOS 27 (no heavy dark blob).
    if isDarkMode {
      restingPillView.backgroundColor = UIColor.white.withAlphaComponent(0.14)
    } else {
      restingPillView.backgroundColor = UIColor.black.withAlphaComponent(0.055)
    }

    if !isNativeLiquidGlassActive {
      capsuleEffectView.layer.borderWidth = 0.75
      capsuleEffectView.layer.borderColor = (isDarkMode
        ? UIColor.white.withAlphaComponent(0.22)
        : UIColor.white.withAlphaComponent(0.75)
      ).cgColor
    }

    let accent: UIColor
    if isDarkMode {
      accent = UIColor(red: 0.45, green: 0.76, blue: 1.0, alpha: 1.0)
    } else if isTorneStyle {
      accent = UIColor(red: 0.0, green: 0.48, blue: 0.96, alpha: 1.0)
    } else {
      accent = UIColor.systemBlue
    }
    let inactive = isDarkMode
      ? UIColor.white.withAlphaComponent(0.90)
      : UIColor.label.withAlphaComponent(0.88)

    for c in inactiveCells { c.applyColor(inactive) }
    for c in activeCells { c.applyColor(accent) }
  }

  private var capsuleRect: CGRect {
    let w = max(120.0, bounds.width - Self.horizontalMargin * 2.0)
    let h = min(Self.capsuleHeight, max(48.0, bounds.height - bottomMargin - Self.topClearance))
    let y = max(Self.topClearance, bounds.height - bottomMargin - h)
    return CGRect(x: Self.horizontalMargin, y: y, width: w, height: h)
  }

  private func slotWidth(in capsuleSize: CGSize) -> CGFloat {
    let count = max(1, specs.count)
    let innerW = max(1.0, capsuleSize.width - Self.innerHorizontalPadding * 2.0)
    return innerW / CGFloat(count)
  }

  private func restingPillFrameInCapsule(atIndex idx: CGFloat) -> CGRect {
    let size = capsuleEffectView.bounds.size
    guard size.width > 0, size.height > 0, !specs.isEmpty else { return .zero }
    let sw = slotWidth(in: size)
    let pillW = max(44.0, sw + 4.0)
    let pillH = max(36.0, size.height - 8.0)
    let centerX = Self.innerHorizontalPadding + (idx + 0.5) * sw
    let rawX = centerX - pillW * 0.5
    let clampedX = min(max(rawX, 3.0), max(3.0, size.width - pillW - 3.0))
    return CGRect(x: clampedX, y: (size.height - pillH) * 0.5, width: pillW, height: pillH)
  }

  private func launchLoupeFlight(to index: Int, releaseVelocity: CGFloat?) {
    let clamped = max(0, min(max(0, specs.count - 1), index))
    let dist = abs(CGFloat(clamped) - pillPos)
    targetPos = CGFloat(clamped)

    if UIAccessibility.isReduceMotionEnabled {
      pillPos = targetPos
      pillVel = 0.0
      loupeAmount = 0.0
      loupeTarget = 0.0
      pulseBump = 0.0
      applyVisualState()
      return
    }

    if let v = releaseVelocity {
      pillVel = min(max(v, -28.0), 28.0)
    } else if dist > 0.05 {
      // Give taps a lively initial impulse toward the destination so the
      // clear-glass droplet immediately stretches & glides like Apple Music.
      let dir: CGFloat = targetPos > pillPos ? 1.0 : -1.0
      let boost = min(14.0, 4.5 + dist * 2.4)
      pillVel = pillVel * 0.35 + dir * boost
    }

    let now = CACurrentMediaTime()
    loupeTarget = 1.0
    if dist < 0.05 {
      // Same-tab tap (e.g. rapid 5-tap): crisp glass droplet pop in place.
      pulseBump = 1.0
      loupeHoldUntil = max(loupeHoldUntil, now + 0.13)
    } else {
      // Tab-to-tab flight: keep clear-glass loupe blooming through arrival
      // and overshoot before melting seamlessly back into the resting pill.
      let holdDuration = dist > 1.5 ? 0.21 : 0.17
      loupeHoldUntil = max(loupeHoldUntil, now + holdDuration)
      capsuleNudgeX = (targetPos > pillPos ? 1.0 : -1.0) * min(2.2, 0.8 + dist * 0.35)
    }
    wakePhysics()
  }

  @objc func stepPhysics(_ link: CADisplayLink) {
    let now = CACurrentMediaTime()
    let rawDt = now - lastTickTimestamp
    lastTickTimestamp = now
    let dt = CGFloat(min(max(rawDt, 1.0 / 240.0), 1.0 / 30.0))

    // 1. Update horizontal spring position when not directly held by finger
    if !isDragging {
      // Sub-stepped semi-implicit Euler for unconditional 120Hz/60Hz stability
      let subSteps = 2
      let h = dt / CGFloat(subSteps)
      for _ in 0..<subSteps {
        let accel = -Self.springStiffness * (pillPos - targetPos) - Self.springDamping * pillVel
        pillVel += accel * h
        pillPos += pillVel * h
      }
    }

    // 2. Decide whether clear-glass loupe should stay active or begin melting
    if !isPressing && !isDragging {
      let distToTarget = abs(pillPos - targetPos)
      let stillFlying = distToTarget > 0.10 || abs(pillVel) > 0.75
      if !stillFlying && now >= loupeHoldUntil {
        loupeTarget = 0.0
      }
    }

    // 3. Smoothly animate loupe bloom (fast crisp pop-in, silky glass melt-out)
    let loupeRate: CGFloat = loupeTarget > loupeAmount ? 32.0 : 12.5
    let alphaStep = 1.0 - exp(-loupeRate * dt)
    loupeAmount += (loupeTarget - loupeAmount) * alphaStep

    // 4. Decay same-tab pulse bump & subtle capsule recoil
    pulseBump *= exp(-16.0 * dt)
    capsuleNudgeX *= exp(-18.0 * dt)

    applyVisualState()

    // 5. Pause displayLink when completely settled (0% idle CPU/GPU cost)
    let settled =
      !isPressing &&
      !isDragging &&
      loupeTarget < 0.01 &&
      loupeAmount < 0.003 &&
      abs(pillPos - targetPos) < 0.001 &&
      abs(pillVel) < 0.01 &&
      pulseBump < 0.003 &&
      abs(capsuleNudgeX) < 0.01

    if settled {
      pillPos = targetPos
      pillVel = 0.0
      loupeAmount = 0.0
      pulseBump = 0.0
      capsuleNudgeX = 0.0
      applyVisualState()
      displayLink?.isPaused = true
    }
  }

  private func applyVisualState() {
    let capSize = capsuleEffectView.bounds.size
    guard capSize.width > 0, capSize.height > 0 else { return }

    let restingLocal = restingPillFrameInCapsule(atIndex: pillPos)
    guard restingLocal.width > 0, restingLocal.height > 0 else { return }

    let speed = isDragging ? abs(dragVelocityIndexPerSec) : abs(pillVel)
    let velStretch = min(0.24, speed * 0.015) * max(loupeAmount, isDragging ? 1.0 : 0.0)
    let bloom = min(1.25, loupeAmount + pulseBump * 0.14)

    // Subtle horizontal recoil on the outer glass capsule during brisk jumps
    let baseCap = capsuleRect
    let shiftedCap = baseCap.offsetBy(dx: capsuleNudgeX, dy: 0.0)
    if capsuleEffectView.frame != shiftedCap {
      capsuleEffectView.frame = shiftedCap
    }

    // Resting pill melts away cleanly whenever the clear-glass loupe blooms
    restingPillView.frame = restingLocal
    restingPillView.alpha = max(0.0, 1.0 - loupeAmount * 1.45)
    if !isNativeLiquidGlassActive {
      restingPillView.layer.cornerRadius = restingLocal.height * 0.5
    }

    // Clear-glass optical loupe blooms outside the top/bottom capsule edge
    // (~70pt tall over a 62pt capsule), matching Apple Music iOS 27 frames.
    let loupeW = restingLocal.width * (1.0 + 0.24 * bloom + velStretch)
    let loupeH = restingLocal.height * (1.0 + 0.30 * bloom - velStretch * 0.20)
    let centerInCapsule = CGPoint(x: restingLocal.midX, y: restingLocal.midY)

    let loupeCenterInHost = CGPoint(
      x: capsuleEffectView.frame.minX + centerInCapsule.x,
      y: capsuleEffectView.frame.minY + centerInCapsule.y
    )
    let loupeVisible = loupeAmount > 0.004
    loupeEffectView.isHidden = !loupeVisible
    if loupeVisible {
      loupeEffectView.bounds = CGRect(x: 0.0, y: 0.0, width: loupeW, height: loupeH)
      loupeEffectView.center = loupeCenterInHost
      loupeEffectView.alpha = min(1.0, loupeAmount * 1.35)
      if !isNativeLiquidGlassActive {
        loupeEffectView.layer.cornerRadius = loupeH * 0.5
      }
    } else {
      loupeEffectView.alpha = 0.0
    }

    // Synchronize the blue active-item clipping lens & even-odd inverse mask
    // with the live pill/loupe geometry so icons passing inside the glass
    // droplet light up blue seamlessly as they refract.
    let lensW = restingLocal.width + (loupeW - restingLocal.width) * min(1.0, loupeAmount)
    let lensH = min(capSize.height, restingLocal.height + (loupeH - restingLocal.height) * min(1.0, loupeAmount))
    let lensRect = CGRect(
      x: centerInCapsule.x - lensW * 0.5,
      y: centerInCapsule.y - lensH * 0.5,
      width: lensW,
      height: lensH
    )

    CATransaction.begin()
    CATransaction.setDisableActions(true)

    activeMaskContainer.frame = lensRect
    activeMaskContainer.layer.cornerRadius = lensRect.height * 0.5
    activeItemsRow.frame = CGRect(
      x: -lensRect.minX,
      y: -lensRect.minY,
      width: capSize.width,
      height: capSize.height
    )

    let cutout = UIBezierPath(rect: capsuleEffectView.contentView.bounds)
    cutout.append(
      UIBezierPath(roundedRect: lensRect, cornerRadius: lensRect.height * 0.5)
    )
    inactiveMaskLayer.frame = capsuleEffectView.contentView.bounds
    inactiveMaskLayer.path = cutout.cgPath

    CATransaction.commit()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let cap = capsuleRect
    capsuleEffectView.frame = cap
    if !isNativeLiquidGlassActive {
      capsuleEffectView.layer.cornerRadius = cap.height * 0.5
    }

    inactiveItemsRow.frame = capsuleEffectView.contentView.bounds
    let sw = slotWidth(in: cap.size)
    for i in 0..<specs.count {
      let cellFrame = CGRect(
        x: Self.innerHorizontalPadding + CGFloat(i) * sw,
        y: 0.0,
        width: sw,
        height: cap.height
      )
      if i < inactiveCells.count {
        inactiveCells[i].frame = cellFrame
      }
      if i < activeCells.count {
        activeCells[i].frame = cellFrame
      }
    }
    applyVisualState()
  }

  // MARK: - Direct Touch, Tap Glass Flight & Horizontal Slide Scrubbing

  private func indexFromCapsuleX(_ x: CGFloat) -> Int {
    guard !specs.isEmpty else { return 0 }
    let sw = slotWidth(in: capsuleEffectView.bounds.size)
    guard sw > 0 else { return 0 }
    let raw = Int(floor((x - Self.innerHorizontalPadding) / sw))
    return max(0, min(specs.count - 1, raw))
  }

  private func continuousIndexFromCapsuleX(_ x: CGFloat) -> CGFloat {
    guard specs.count > 1 else { return 0.0 }
    let sw = slotWidth(in: capsuleEffectView.bounds.size)
    guard sw > 0 else { return 0.0 }
    return (x - Self.innerHorizontalPadding - sw * 0.5) / sw
  }

  private static func rubberBand(_ raw: CGFloat, maxIndex: Int) -> CGFloat {
    let maxF = CGFloat(max(0, maxIndex))
    if raw < 0.0 {
      let over = -raw
      return -((over * 0.70 * 0.32) / (0.70 + 0.32 * over))
    }
    if raw > maxF {
      let over = raw - maxF
      return maxF + ((over * 0.70 * 0.32) / (0.70 + 0.32 * over))
    }
    return raw
  }

  private static func projectMomentum(_ current: CGFloat, velocity: CGFloat) -> CGFloat {
    let decel: CGFloat = 0.990
    let delta = (velocity / 1000.0) * decel / (1.0 - decel)
    return current + min(max(delta, -1.5), 1.5)
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = touches.first, !specs.isEmpty else { return }
    let pt = touch.location(in: capsuleEffectView)
    touchDownInCapsule = pt
    lastTouchXInCapsule = pt.x
    lastTouchTimestamp = touch.timestamp
    dragVelocityIndexPerSec = 0.0
    isDragging = false
    isPressing = true

    pressedTabIndex = indexFromCapsuleX(pt.x)
    lastHoveredDragIndex = pressedTabIndex
    let fingerIdx = continuousIndexFromCapsuleX(pt.x)
    let dist = abs(fingerIdx - pillPos)
    grabOffsetIndex = dist <= 0.65 ? (pillPos - fingerIdx) : 0.0

    selectionFeedback.prepare()

    // Bloom the clear-glass loupe immediately on touch-down so every tap &
    // hold starts from live glass rather than a dull gray circle.
    if !UIAccessibility.isReduceMotionEnabled {
      loupeTarget = 1.0
      wakePhysics()
    }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard isPressing, let touch = touches.first, !specs.isEmpty else { return }
    let pt = touch.location(in: capsuleEffectView)
    let dxTotal = pt.x - touchDownInCapsule.x
    let dt = touch.timestamp - lastTouchTimestamp
    let sw = slotWidth(in: capsuleEffectView.bounds.size)
    if dt > 0.0005, sw > 0 {
      let instantV = ((pt.x - lastTouchXInCapsule) / sw) / CGFloat(dt)
      dragVelocityIndexPerSec = dragVelocityIndexPerSec * 0.45 + instantV * 0.55
    }
    lastTouchXInCapsule = pt.x
    lastTouchTimestamp = touch.timestamp

    if !isDragging && abs(dxTotal) >= Self.dragThreshold {
      isDragging = true
      pillVel = 0.0
      loupeTarget = 1.0
      wakePhysics()
    }

    if isDragging {
      let raw = continuousIndexFromCapsuleX(pt.x) + grabOffsetIndex
      pillPos = Self.rubberBand(raw, maxIndex: specs.count - 1)
      let hovered = max(0, min(specs.count - 1, Int(pillPos.rounded())))
      if hovered != lastHoveredDragIndex {
        lastHoveredDragIndex = hovered
        selectionFeedback.selectionChanged()
        selectionFeedback.prepare()
      }
      applyVisualState()
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard isPressing, let touch = touches.first else { return }
    let pt = touch.location(in: capsuleEffectView)
    let wasDragging = isDragging
    isPressing = false
    isDragging = false

    if wasDragging {
      let projected = Self.projectMomentum(pillPos, velocity: dragVelocityIndexPerSec)
      let target = max(0, min(specs.count - 1, Int(projected.rounded())))
      let changed = target != selectedIndex
      selectedIndex = target
      if changed {
        selectionFeedback.selectionChanged()
      }
      launchLoupeFlight(to: target, releaseVelocity: dragVelocityIndexPerSec)
      onSelectIndex?(target)
      return
    }

    let outVertically = pt.y < -28.0 || pt.y > capsuleEffectView.bounds.height + 32.0
    if outVertically {
      loupeTarget = 0.0
      targetPos = CGFloat(selectedIndex)
      wakePhysics()
      return
    }

    // Crisp tap: immediately fly the blooming clear-glass loupe to the tapped
    // tab (or pop cleanly in place on same-tab / 5-tap reselects).
    let tapped = indexFromCapsuleX(pt.x)
    let changed = tapped != selectedIndex
    selectedIndex = tapped
    if changed {
      selectionFeedback.selectionChanged()
    }
    launchLoupeFlight(to: tapped, releaseVelocity: nil)
    onSelectIndex?(tapped)
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    isPressing = false
    isDragging = false
    loupeTarget = 0.0
    targetPos = CGFloat(selectedIndex)
    wakePhysics()
  }
}
