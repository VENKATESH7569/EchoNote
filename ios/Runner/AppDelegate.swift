import AVFoundation
import Flutter
import Security
import UIKit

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
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "EchoNoteAudioBridge") {
      EchoNoteAudioBridge.shared.register(with: registrar)
    }
  }
}

private final class StreamHandlerProxy: NSObject, FlutterStreamHandler {
  private let onChange: (FlutterEventSink?) -> Void

  init(onChange: @escaping (FlutterEventSink?) -> Void) {
    self.onChange = onChange
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    onChange(events)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    onChange(nil)
    return nil
  }
}

private final class EchoNoteAudioBridge: NSObject {
  static let shared = EchoNoteAudioBridge()

  private var audioSink: FlutterEventSink?
  private var controlSink: FlutterEventSink?
  private var audioStreamHandler: StreamHandlerProxy?
  private var controlStreamHandler: StreamHandlerProxy?

  private var audioEngine: AVAudioEngine?
  private var isCapturing = false
  private var isPaused = false
  private var interruptionObserver: NSObjectProtocol?
  private var routeChangeObserver: NSObjectProtocol?

  private let targetFormat = AVAudioFormat(
    commonFormat: .pcmFormatInt16,
    sampleRate: 16000,
    channels: 1,
    interleaved: true
  )!

  func register(with registrar: FlutterPluginRegistrar) {
    let messenger = registrar.messenger()
    let methodChannel = FlutterMethodChannel(
      name: "com.echonote/audio",
      binaryMessenger: messenger
    )
    let audioChannel = FlutterEventChannel(
      name: "com.echonote/audio_stream",
      binaryMessenger: messenger
    )
    let controlChannel = FlutterEventChannel(
      name: "com.echonote/audio_events",
      binaryMessenger: messenger
    )

    let aHandler = StreamHandlerProxy { [weak self] sink in
      self?.audioSink = sink
    }
    let cHandler = StreamHandlerProxy { [weak self] sink in
      self?.controlSink = sink
    }
    audioStreamHandler = aHandler
    controlStreamHandler = cHandler
    audioChannel.setStreamHandler(aHandler)
    controlChannel.setStreamHandler(cHandler)

    methodChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
    }
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getCapabilities":
      result([
        "platform": "ios",
        "supportsSystemLoopback": false,
        "supportsTray": false,
        "supportsBackgroundService": true,
      ])
    case "startCapture":
      let args = call.arguments as? [String: Any] ?? [:]
      let captureMic = (args["captureMic"] as? Bool) ?? true
      startCapture(captureMic: captureMic, result: result)
    case "stopCapture":
      stopCapture()
      result(nil)
    case "pauseCapture":
      isPaused = true
      emitControl("paused")
      result(nil)
    case "resumeCapture":
      isPaused = false
      emitControl("resumed")
      result(nil)
    case "moveToBackground":
      // iOS keeps audio active when UIBackgroundModes=audio is enabled.
      result(nil)
    case "setHideOnClose", "openFolder":
      result(nil)
    case "saveEncryptedSecrets":
      let payload = (call.arguments as? String) ?? "{}"
      EchoNoteKeychainVault.save(payload)
      result(nil)
    case "loadEncryptedSecrets":
      result(EchoNoteKeychainVault.load())
    case "wipeEncryptedSecrets":
      EchoNoteKeychainVault.wipe()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startCapture(captureMic: Bool, result: @escaping FlutterResult) {
    if !captureMic {
      emitControl("iOS does not allow direct system-wide audio loopback; enable Microphone mode.")
      result(false)
      return
    }

    requestRecordPermission { [weak self] granted in
      guard let self = self else { return }
      guard granted else {
        self.emitControl("Microphone permission denied in Settings > Privacy & Security > Microphone.")
        result(false)
        return
      }
      let ok = self.beginAudioEngine()
      result(ok)
    }
  }

  private func requestRecordPermission(_ completion: @escaping (Bool) -> Void) {
    if #available(iOS 17.0, *) {
      AVAudioApplication.requestRecordPermission { granted in
        DispatchQueue.main.async {
          completion(granted)
        }
      }
    } else {
      AVAudioSession.sharedInstance().requestRecordPermission { granted in
        DispatchQueue.main.async {
          completion(granted)
        }
      }
    }
  }

  private func beginAudioEngine() -> Bool {
    stopCapture(emitEvent: false)

    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(
        .playAndRecord,
        mode: .measurement,
        options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers]
      )
      try session.setPreferredSampleRate(16000)
      try session.setActive(true)
    } catch {
      emitControl("Failed to start iOS audio session: \(error.localizedDescription)")
      return false
    }

    let engine = AVAudioEngine()
    let inputNode = engine.inputNode
    let inputFormat = inputNode.outputFormat(forBus: 0)
    guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
      emitControl("No active microphone input hardware detected on this iOS device.")
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
      return false
    }

    guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
      emitControl("Unable to initialize 16kHz iOS audio resampler.")
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
      return false
    }

    inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) {
      [weak self] buffer, _ in
      guard let self = self, self.isCapturing, !self.isPaused else { return }
      self.processBuffer(buffer, sourceFormat: inputFormat, converter: converter)
    }

    interruptionObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.interruptionNotification,
      object: session,
      queue: .main
    ) { [weak self] note in
      guard let self = self,
            let info = note.userInfo,
            let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
      if type == .began {
        self.isPaused = true
        self.emitControl("paused")
      } else if type == .ended {
        try? AVAudioSession.sharedInstance().setActive(true)
        self.isPaused = false
        self.emitControl("resumed")
      }
    }

    routeChangeObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.routeChangeNotification,
      object: session,
      queue: .main
    ) { [weak self] note in
      guard let self = self, self.isCapturing,
            let info = note.userInfo,
            let rawReason = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
            let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
      if reason == .newDeviceAvailable || reason == .oldDeviceUnavailable {
        let wasPaused = self.isPaused
        if self.beginAudioEngine() && wasPaused {
          self.isPaused = true
        }
      }
    }

    do {
      try engine.start()
      audioEngine = engine
      isCapturing = true
      isPaused = false
      emitControl("started")
      return true
    } catch {
      inputNode.removeTap(onBus: 0)
      emitControl("Failed to start AVAudioEngine: \(error.localizedDescription)")
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
      return false
    }
  }

  private func stopCapture(emitEvent: Bool = true) {
    isCapturing = false
    isPaused = false
    if let obs = interruptionObserver {
      NotificationCenter.default.removeObserver(obs)
      interruptionObserver = nil
    }
    if let routeObs = routeChangeObserver {
      NotificationCenter.default.removeObserver(routeObs)
      routeChangeObserver = nil
    }
    if let engine = audioEngine {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      audioEngine = nil
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    if emitEvent {
      emitControl("stopped")
    }
  }

  private func processBuffer(
    _ buffer: AVAudioPCMBuffer,
    sourceFormat: AVAudioFormat,
    converter: AVAudioConverter
  ) {
    let ratio = targetFormat.sampleRate / max(sourceFormat.sampleRate, 1.0)
    let outCapacity = max(AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64, 512)
    guard let outBuffer = AVAudioPCMBuffer(
      pcmFormat: targetFormat,
      frameCapacity: outCapacity
    ) else { return }

    var provided = false
    var convError: NSError?
    let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
      if provided {
        outStatus.pointee = .noDataNow
        return nil
      }
      provided = true
      outStatus.pointee = .haveData
      return buffer
    }

    guard status != .error, outBuffer.frameLength > 0,
          let int16Channel = outBuffer.int16ChannelData else { return }

    let frames = Int(outBuffer.frameLength)
    let samplesPtr = int16Channel[0]
    var sumSquares = 0.0
    for i in 0..<frames {
      let normalized = Double(samplesPtr[i]) / 32768.0
      sumSquares += normalized * normalized
    }
    let rms = sqrt(sumSquares / Double(max(frames, 1)))
    let data = Data(bytes: samplesPtr, count: frames * MemoryLayout<Int16>.size)

    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.isCapturing, !self.isPaused else { return }
      self.audioSink?([
        "source": "mic",
        "pcm16": FlutterStandardTypedData(bytes: data),
        "rms": rms,
      ])
    }
  }

  private func emitControl(_ message: String) {
    DispatchQueue.main.async { [weak self] in
      self?.controlSink?(message)
    }
  }
}

private enum EchoNoteKeychainVault {
  private static let service = "com.echonote.vault"
  private static let account = "api_secrets"

  static func save(_ value: String) {
    guard let data = value.data(using: .utf8) else { return }
    wipe()
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      kSecValueData as String: data,
    ]
    SecItemAdd(query as CFDictionary, nil)
  }

  static func load() -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess, let data = item as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  static func wipe() {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    SecItemDelete(query as CFDictionary)
  }
}
