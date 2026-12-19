import AVFoundation
import UIKit
import Vision
import VisionKit

/// Only the system scanner sees camera frames. Never read the clipboard here.
@MainActor
final class PairingScanner: NSObject, DataScannerViewControllerDelegate {
    enum Failure: String, Error {
        case busy, cameraDenied, cameraUnavailable, cancelled, noForeground
    }

    private var completion: ((Result<String, Failure>) -> Void)?
    private var scanner: DataScannerViewController?

    func scan(_ callback: @escaping (Result<String, Failure>) -> Void) {
        guard completion == nil else {
            callback(.failure(.busy))
            return
        }
        guard DataScannerViewController.isSupported else {
            callback(.failure(.cameraUnavailable))
            return
        }
        completion = callback
        Task { @MainActor [weak self] in
            guard let self else { return }
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
            default: allowed = false
            }
            guard allowed else { finish(.failure(.cameraDenied)); return }
            present()
        }
    }

    private func present() {
        guard DataScannerViewController.isAvailable else {
            finish(.failure(.cameraUnavailable))
            return
        }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.keyWindow != nil }
        guard let root = scene?.keyWindow?.rootViewController,
              root.presentedViewController == nil, root.viewIfLoaded?.window != nil
        else {
            finish(.failure(.noForeground))
            return
        }
        let reader = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            recognizesMultipleItems: false,
            isHighlightingEnabled: true
        )
        scanner = reader
        reader.delegate = self
        reader.navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        let sheet = UINavigationController(rootViewController: reader)
        sheet.modalPresentationStyle = .fullScreen
        NotificationCenter.default.addObserver(self, selector: #selector(enteredBackground(_:)),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        root.present(sheet, animated: true) { [weak self, weak reader] in
            guard let self, let reader, self.scanner === reader else { return }
            do { try reader.startScanning() }
            catch { self.finish(.failure(.cameraUnavailable)) }
        }
    }

    @objc private func enteredBackground(_ notification: Notification) { cancel() }

    @objc private func cancel() {
        finish(.failure(.cancelled))
    }

    func dataScanner(_ dataScanner: DataScannerViewController,
                     didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
        guard scanner === dataScanner else { return }
        for item in addedItems {
            if case let .barcode(barcode) = item,
               let value = barcode.payloadStringValue, !value.isEmpty {
                finish(.success(value))
                return
            }
        }
    }

    func dataScanner(_ dataScanner: DataScannerViewController,
                     becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
        guard scanner === dataScanner else { return }
        finish(.failure(.cameraUnavailable))
    }

    private func finish(_ value: Result<String, Failure>) {
        guard let callback = completion else { return }
        completion = nil
        NotificationCenter.default.removeObserver(self, name: UIApplication.didEnterBackgroundNotification,
                                                  object: nil)
        let reader = scanner
        scanner = nil
        reader?.delegate = nil
        reader?.stopScanning()
        if let sheet = reader?.navigationController, sheet.presentingViewController != nil {
            sheet.dismiss(animated: true) { callback(value) }
        } else {
            callback(value)
        }
    }
}
