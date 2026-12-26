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
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DeviceTimezone") {
      let channel = FlutterMethodChannel(name: "dev.blasto.bots_app/timezone", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        if call.method == "identifier" {
          result(TimeZone.current.identifier)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CarVoice") {
      BlastoVoice.shared.attach(registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "BlastoAccounts") {
      BlastoAccounts.attach(registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "BlastoQr") {
      BlastoQr.attach(registrar.messenger())
    }
  }
}

enum BlastoAccounts {
  static let group = "4A65AJT797.dev.blasto.shared"
  static let service = "dev.blasto.shared.accounts"
  static let account = "blasto_accounts_v1"

  static func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "dev.blasto.shared.accounts", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "read", "sync":
        result(read() ?? "")
      case "write":
        write(call.arguments as? String ?? "")
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  static func read() -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrAccessGroup as String: group,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess, let data = item as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  static func write(_ json: String) {
    let data = Data(json.utf8)
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrAccessGroup as String: group,
    ]
    let update: [String: Any] = [kSecValueData as String: data]
    let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
    if status == errSecItemNotFound {
      var add = query
      add[kSecValueData as String] = data
      add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
      SecItemAdd(add as CFDictionary, nil)
    }
  }
}

import AVFoundation
import Speech

final class BlastoVoice: NSObject, AVSpeechSynthesizerDelegate {
  static let shared = BlastoVoice()
  private var channel: FlutterMethodChannel?
  private var ready = false
  var refresh: (() -> Void)?
  private let synth = AVSpeechSynthesizer()
  private let engine = AVAudioEngine()
  private var task: SFSpeechRecognitionTask?
  private var recognizer: SFSpeechRecognizer?
  private var pending: FlutterResult?
  private var current: AVSpeechUtterance?
  private var silence: DispatchWorkItem?
  private var tapped = false
  private var generation = 0
  private let session = AVAudioSession.sharedInstance()

  func attach(_ messenger: FlutterBinaryMessenger) {
    ready = false
    synth.delegate = self
    channel = FlutterMethodChannel(name: "dev.blasto.bots_app/car_voice", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      if call.method == "ready" {
        self.ready = true
        result("CarPlay · Siri")
        self.refresh?()
        return
      }
      guard let args = call.arguments as? [String: String],
            ["listen", "speak"].contains(call.method) else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard self.pending == nil else {
        result(FlutterError(code: "busy", message: nil, details: nil))
        return
      }
      self.pending = result
      self.generation += 1
      let id = self.generation
      let language = args["locale"] == "es" ? "es-ES" : "en-US"
      let listening = call.method == "listen"
      DispatchQueue.main.asyncAfter(deadline: .now() + (listening ? 16 : 28)) {
        if id == self.generation { self.finish(nil) }
      }
      if listening {
        SFSpeechRecognizer.requestAuthorization { status in
          DispatchQueue.main.async {
            guard id == self.generation else { return }
            guard status == .authorized else { return self.finish(nil) }
            let callback: (Bool) -> Void = { allowed in
              DispatchQueue.main.async {
                guard id == self.generation else { return }
                if allowed { self.listen(language, id) } else { self.finish(nil) }
              }
            }
            if #available(iOS 17, *) {
              AVAudioApplication.requestRecordPermission(completionHandler: callback)
            } else {
              self.session.requestRecordPermission(callback)
            }
          }
        }
      } else {
        do {
          try self.session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
          try self.session.setActive(true)
          let line = AVSpeechUtterance(string: args["text"] ?? "")
          line.voice = AVSpeechSynthesisVoice(language: language)
          self.current = line
          self.synth.speak(line)
        } catch { self.finish(nil) }
      }
    }
  }

  func invoke(_ method: String, source: String, command: String = "", retries: Int = 20,
              completion: @escaping (Any?) -> Void) {
    guard ready, let channel else {
      if retries == 0 { return completion(nil) }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
        self.invoke(method, source: source, command: command, retries: retries - 1, completion: completion)
      }
      return
    }
    channel.invokeMethod(method, arguments: ["source": source, "command": command], result: completion)
  }

  private func listen(_ language: String, _ id: Int) {
    do {
      guard let service = SFSpeechRecognizer(locale: Locale(identifier: language)),
            service.isAvailable else { return finish(nil) }
      recognizer = service
      try session.setCategory(.playAndRecord, mode: .measurement, options: .duckOthers)
      try session.setActive(true)
      let request = SFSpeechAudioBufferRecognitionRequest()
      request.shouldReportPartialResults = true
      let node = engine.inputNode
      let format = node.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0 else { return finish(nil) }
      node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
        request.append(buffer)
      }
      tapped = true
      try engine.start()
      task = service.recognitionTask(with: request) { result, error in
        DispatchQueue.main.async {
          guard id == self.generation else { return }
          self.silence?.cancel()
          guard error == nil, let result else { return self.finish(nil) }
          if result.isFinal { return self.finish(result.bestTranscription.formattedString) }
          // End input after a pause. Only the final transcript can authorize a command.
          let stop = DispatchWorkItem { [weak self] in
            guard let self, self.generation == id, self.tapped else { return }
            self.engine.stop()
            self.engine.inputNode.removeTap(onBus: 0)
            self.tapped = false
            request.endAudio()
          }
          self.silence = stop
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: stop)
        }
      }
    } catch { finish(nil) }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    if current === utterance { finish("") }
  }

  private func finish(_ value: String?) {
    guard let result = pending else { return }
    generation += 1
    pending = nil
    current = nil
    silence?.cancel()
    silence = nil
    synth.stopSpeaking(at: .immediate)
    if tapped {
      engine.stop()
      engine.inputNode.removeTap(onBus: 0)
      tapped = false
    }
    task?.cancel()
    task = nil
    recognizer = nil
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
    if let value { result(value) }
    else { result(FlutterError(code: "audio", message: nil, details: nil)) }
  }
}
