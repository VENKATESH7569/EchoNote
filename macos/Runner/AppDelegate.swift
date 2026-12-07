import AVFoundation
import Cocoa
import CoreMedia
import FlutterMacOS
import Security

#if canImport(ScreenCaptureKit)
import ScreenCaptureKit
#endif

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return !EchoNoteMacAudioBridge.shared.shouldHideOnClose
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      EchoNoteMacAudioBridge.shared.showMainWindow()
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

private final class MacStreamHandlerProxy: NSObject, FlutterStreamHandler {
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

final class EchoNoteMacAudioBridge: NSObject, NSWindowDelegate {
  static let shared = EchoNoteMacAudioBridge()

  var shouldHideOnClose = true

  private weak var mainWindow: NSWindow?
  private var statusItem: NSStatusItem?
  private var audioSink: FlutterEventSink?
  private var controlSink: FlutterEventSink?
  private var audioStreamHandler: MacStreamHandlerProxy?
  private var controlStreamHandler: MacStreamHandlerProxy?

  private var audioEngine: AVAudioEngine?
  private var isCapturing = false
  private var isPaused = false

  private let audioQueue = DispatchQueue(label: "com.echonote.macos.audio")
  private var scConverter: AVAudioConverter?
  private var scSourceFormat: AVAudioFormat?
  private var scStreamAny: Any?

  private let targetFormat = AVAudioFormat(
    commonFormat: .pcmFormatInt16,
    sampleRate: 16000,
    channels: 1,
    interleaved: true
  )!

  func register(with registrar: FlutterPluginRegistrar, window: NSWindow) {
    mainWindow = window
    window.delegate = self

    let messenger = registrar.messenger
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

    let aHandler = MacStreamHandlerProxy { [weak self] sink in
      self?.audioSink = sink
    }
    let cHandler = MacStreamHandlerProxy { [weak self] sink in
      self?.controlSink = sink
    }
    audioStreamHandler = aHandler
    controlStreamHandler = cHandler
    audioChannel.setStreamHandler(aHandler)
    controlChannel.setStreamHandler(cHandler)

    methodChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
    }

    setupTrayIcon()
  }

  func showMainWindow() {
    DispatchQueue.main.async { [weak self] in
      guard let window = self?.mainWindow else { return }
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if shouldHideOnClose {
      sender.orderOut(nil)
      return false
    }
    return true
  }

  private func setupTrayIcon() {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.statusItem == nil else { return }
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      if let button = item.button {
        if let symbol = NSImage(systemSymbolName: "waveform", accessibilityDescription: "EchoNote") {
          button.image = symbol
        } else {
          button.title = "EN"
        }
        button.toolTip = "EchoNote v1.0.3 — AI Meeting Assistant"
      }
      let menu = NSMenu()
      menu.addItem(withTitle: "Open EchoNote", action: #selector(self.trayOpenWindow), keyEquivalent: "").target = self
      menu.addItem(.separator())
      menu.addItem(withTitle: "Start Listening", action: #selector(self.trayStart), keyEquivalent: "").target = self
      menu.addItem(withTitle: "Pause / Resume", action: #selector(self.trayTogglePause), keyEquivalent: "").target = self
      menu.addItem(withTitle: "Stop & Save Meeting", action: #selector(self.trayStop), keyEquivalent: "").target = self
      menu.addItem(.separator())
      menu.addItem(withTitle: "Quit EchoNote", action: #selector(self.trayQuit), keyEquivalent: "q").target = self
      item.menu = menu
      self.statusItem = item
    }
  }

  @objc private func trayOpenWindow() {
    showMainWindow()
  }

  @objc private func trayStart() {
    showMainWindow()
    emitControl("tray_start")
  }

  @objc private func trayTogglePause() {
    emitControl("tray_toggle_pause")
  }

  @objc private func trayStop() {
    emitControl("tray_stop")
  }

  @objc private func trayQuit() {
    stopCapture(emitEvent: false)
    NSApp.terminate(nil)
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getCapabilities":
      var supportsLoopback = false
      if #available(macOS 13.0, *) {
        #if canImport(ScreenCaptureKit)
        supportsLoopback = true
        #endif
      }
      result([
        "platform": "macos",
        "supportsSystemLoopback": supportsLoopback,
        "supportsTray": true,
        "supportsBackgroundService": true,
      ])
    case "startCapture":
      let args = call.arguments as? [String: Any] ?? [:]
      let captureMic = (args["captureMic"] as? Bool) ?? true
      let captureSystem = (args["captureSystem"] as? Bool) ?? true
      startCapture(captureMic: captureMic, captureSystem: captureSystem, result: result)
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
      DispatchQueue.main.async { [weak self] in
        if self?.shouldHideOnClose == true {
          self?.mainWindow?.orderOut(nil)
        } else {
          self?.mainWindow?.miniaturize(nil)
        }
      }
      result(nil)
    case "setHideOnClose":
      shouldHideOnClose = (call.arguments as? Bool) ?? true
      result(nil)
    case "openFolder":
      if let folderPath = call.arguments as? String, !folderPath.isEmpty {
        NSWorkspace.shared.open(URL(fileURLWithPath: folderPath))
      }
      result(nil)
    case "saveEncryptedSecrets":
      let payload = (call.arguments as? String) ?? "{}"
      EchoNoteMacKeychainVault.save(payload)
      result(nil)
    case "loadEncryptedSecrets":
      result(EchoNoteMacKeychainVault.load())
    case "wipeEncryptedSecrets":
      EchoNoteMacKeychainVault.wipe()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startCapture(
    captureMic: Bool,
    captureSystem: Bool,
    result: @escaping FlutterResult
  ) {
    stopCapture(emitEvent: false)
    isCapturing = true
    isPaused = false

    let completeStart: (Bool, Bool) -> Void = { [weak self] micOk, sysOk in
      guard let self = self else { return }
      let started = micOk || sysOk
      if started {
        self.emitControl("started")
      } else {
        self.stopCapture(emitEvent: false)
      }
      DispatchQueue.main.async {
        result(started)
      }
    }

    let startSystemIfNeeded: (Bool) -> Void = { [weak self] micOk in
      guard let self = self else { return }
      if !captureSystem {
        completeStart(micOk, false)
        return
      }
      self.startSystemAudioCapture { sysOk in
        completeStart(micOk, sysOk)
      }
    }

    if captureMic {
      requestMicPermission { [weak self] granted in
        guard let self = self else { return }
        let micOk = granted ? self.startMicEngine() : false
        if !granted {
          self.emitControl(
            "Microphone permission denied in System Settings > Privacy & Security > Microphone."
          )
        }
        startSystemIfNeeded(micOk)
      }
    } else {
      startSystemIfNeeded(false)
    }
  }

  private func requestMicPermission(_ completion: @escaping (Bool) -> Void) {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      completion(true)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .audio) { granted in
        DispatchQueue.main.async {
          completion(granted)
        }
      }
    default:
      completion(false)
    }
  }

  private func startMicEngine() -> Bool {
    let engine = AVAudioEngine()
    let inputNode = engine.inputNode
    let inputFormat = inputNode.outputFormat(forBus: 0)
    guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
      emitControl("No active microphone input device detected on macOS.")
      return false
    }
    guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
      emitControl("Unable to create 16kHz mic converter.")
      return false
    }

    inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) {
      [weak self] buffer, _ in
      guard let self = self, self.isCapturing, !self.isPaused else { return }
      self.emitConvertedPCM(
        buffer: buffer,
        sourceFormat: inputFormat,
        converter: converter,
        sourceName: "mic"
      )
    }

    do {
      try engine.start()
      audioEngine = engine
      return true
    } catch {
      inputNode.removeTap(onBus: 0)
      emitControl("Failed to start macOS mic capture: \(error.localizedDescription)")
      return false
    }
  }

  private func startSystemAudioCapture(_ completion: @escaping (Bool) -> Void) {
    #if canImport(ScreenCaptureKit)
    if #available(macOS 13.0, *) {
      SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) {
        [weak self] content, error in
        guard let self = self else {
          completion(false)
          return
        }
        if let error = error {
          self.emitControl(
            "System audio needs Screen & System Audio Recording permission in System Settings > Privacy & Security (\(error.localizedDescription))."
          )
          completion(false)
          return
        }
        guard let display = content?.displays.first else {
          self.emitControl("No active macOS display available for ScreenCaptureKit audio.")
          completion(false)
          return
        }

        let selfApps = (content?.applications ?? []).filter {
          $0.bundleIdentifier == Bundle.main.bundleIdentifier
        }
        let filter = SCContentFilter(
          display: display,
          excludingApplications: selfApps,
          exceptingWindows: []
        )
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        config.width = 16
        config.height = 16
        config.queueDepth = 4
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        do {
          try stream.addStreamOutput(
            self,
            type: .audio,
            sampleHandlerQueue: self.audioQueue
          )
        } catch {
          self.emitControl("Failed to attach macOS audio stream output: \(error.localizedDescription)")
          completion(false)
          return
        }

        stream.startCapture { startError in
          if let startError = startError {
            self.emitControl(
              "Failed to start macOS system audio capture: \(startError.localizedDescription)"
            )
            completion(false)
          } else {
            self.scStreamAny = stream
            completion(true)
          }
        }
      }
      return
    }
    #endif
    emitControl("macOS system audio capture requires macOS 13.0 or newer.")
    completion(false)
  }

  func stopCapture(emitEvent: Bool = true) {
    isCapturing = false
    isPaused = false

    if let engine = audioEngine {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      audioEngine = nil
    }

    #if canImport(ScreenCaptureKit)
    if #available(macOS 13.0, *), let stream = scStreamAny as? SCStream {
      scStreamAny = nil
      stream.stopCapture { _ in }
    }
    #endif
    audioQueue.async { [weak self] in
      self?.scConverter = nil
      self?.scSourceFormat = nil
    }

    if emitEvent {
      emitControl("stopped")
    }
  }

  private func emitConvertedPCM(
    buffer: AVAudioPCMBuffer,
    sourceFormat: AVAudioFormat,
    converter: AVAudioConverter,
    sourceName: String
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
        "source": sourceName,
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

#if canImport(ScreenCaptureKit)
@available(macOS 13.0, *)
extension EchoNoteMacAudioBridge: SCStreamOutput {
  func stream(
    _ stream: SCStream,
    didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .audio, isCapturing, !isPaused else { return }
    guard CMSampleBufferIsValid(sampleBuffer),
          let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
    let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
    guard frameCount > 0 else { return }

    let srcFormat = AVAudioFormat(cmAudioFormatDescription: formatDesc)
    if scConverter == nil || scSourceFormat != srcFormat {
      scSourceFormat = srcFormat
      scConverter = AVAudioConverter(from: srcFormat, to: targetFormat)
    }
    guard let converter = scConverter,
          let srcBuffer = AVAudioPCMBuffer(
            pcmFormat: srcFormat,
            frameCapacity: AVAudioFrameCount(frameCount)
          ) else { return }
    srcBuffer.frameLength = AVAudioFrameCount(frameCount)

    let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
      sampleBuffer,
      at: 0,
      frameCount: Int32(frameCount),
      into: srcBuffer.mutableAudioBufferList
    )
    guard status == noErr else { return }

    emitConvertedPCM(
      buffer: srcBuffer,
      sourceFormat: srcFormat,
      converter: converter,
      sourceName: "system"
    )
  }
}
#endif

private enum EchoNoteMacKeychainVault {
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
