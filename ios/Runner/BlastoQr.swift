import AVFoundation
import Flutter
import UIKit

enum BlastoQr {
  static func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "dev.blasto.bots_app/qr",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "scan" {
        let cancel = (call.arguments as? [String: Any])?["cancel"] as? String ?? "Cancel"
        BlastoQrScanner.shared.scan(cancel: cancel, result: result)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

final class BlastoQrScanner: NSObject, AVCaptureMetadataOutputObjectsDelegate {
  static let shared = BlastoQrScanner()
  private var result: FlutterResult?
  private var session: AVCaptureSession?
  private var controller: UIViewController?
  private var cancelTitle = "Cancel"

  func scan(cancel: String, result: @escaping FlutterResult) {
    cancelTitle = cancel
    if self.result != nil {
      result(nil)
      return
    }
    self.result = result
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      present()
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { granted in
        DispatchQueue.main.async {
          if granted {
            self.present()
          } else {
            self.finish(nil)
          }
        }
      }
    default:
      finish(nil)
    }
  }

  private func present() {
    guard
      let root = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .flatMap({ $0.windows })
        .first(where: { $0.isKeyWindow })?
        .rootViewController
    else {
      finish(nil)
      return
    }
    guard let device = AVCaptureDevice.default(for: .video),
      let input = try? AVCaptureDeviceInput(device: device)
    else {
      finish(nil)
      return
    }
    let session = AVCaptureSession()
    session.beginConfiguration()
    if session.canAddInput(input) { session.addInput(input) }
    let output = AVCaptureMetadataOutput()
    if session.canAddOutput(output) { session.addOutput(output) }
    output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
    if output.availableMetadataObjectTypes.contains(.qr) {
      output.metadataObjectTypes = [.qr]
    }
    session.commitConfiguration()
    let preview = AVCaptureVideoPreviewLayer(session: session)
    preview.videoGravity = .resizeAspectFill
    let screen = QrPreviewController(preview: preview, cancel: cancelTitle) { [weak self] in
      self?.finish(nil)
    }
    screen.modalPresentationStyle = .fullScreen
    self.session = session
    controller = screen
    root.present(screen, animated: true) {
      DispatchQueue.global(qos: .userInitiated).async {
        session.startRunning()
      }
    }
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput,
    didOutput metadataObjects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    guard
      let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
      object.type == .qr,
      let value = object.stringValue,
      !value.isEmpty
    else { return }
    finish(value)
  }

  private func finish(_ value: String?) {
    session?.stopRunning()
    session = nil
    let callback = result
    result = nil
    let screen = controller
    controller = nil
    if let screen, screen.presentingViewController != nil {
      screen.dismiss(animated: true) { callback?(value) }
    } else {
      callback?(value)
    }
  }
}

private final class QrPreviewController: UIViewController {
  private let preview: AVCaptureVideoPreviewLayer
  private let cancelTitle: String
  private let onCancel: () -> Void

  init(
    preview: AVCaptureVideoPreviewLayer,
    cancel: String,
    onCancel: @escaping () -> Void
  ) {
    self.preview = preview
    self.cancelTitle = cancel
    self.onCancel = onCancel
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    preview.frame = view.bounds
    view.layer.addSublayer(preview)
    let close = UIButton(type: .system)
    close.setTitle(cancelTitle, for: .normal)
    close.setTitleColor(.white, for: .normal)
    close.addTarget(self, action: #selector(cancel), for: .touchUpInside)
    close.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(close)
    NSLayoutConstraint.activate([
      close.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
      close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
    ])
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    preview.frame = view.bounds
  }

  @objc private func cancel() { onCancel() }
}
