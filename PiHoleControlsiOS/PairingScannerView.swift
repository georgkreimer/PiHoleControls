import SwiftUI
import VisionKit
import Vision
import AVFoundation
import PiHoleKit

struct PairingScannerView: View {
    let onScan: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var permissionGranted = false
    @State private var checkedPermission = false
    @State private var scannerFailed = false

    private var usesTestScanner: Bool {
        #if DEBUG && targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("--ui-testing")
        #else
        return false
        #endif
    }

    var body: some View {
        NavigationStack {
            Group {
                if usesTestScanner {
                    Button("Scan Fixture Code") {
                        let arguments = ProcessInfo.processInfo.arguments
                        if arguments.contains("--invalid-pairing") {
                            onScan("invalid-fixture-code")
                        } else if let pairing = try? PairingConfiguration(name: "Test Pi-hole",
                            host: "http://pihole.example.ts.net", token: "fixture-only-never-production",
                            allowSelfSignedCert: arguments.contains("--unverified-pairing")),
                            let encoded = try? pairing.encodedString() {
                            onScan(encoded)
                        }
                    }
                } else if permissionGranted && DataScannerViewController.isSupported && DataScannerViewController.isAvailable && !scannerFailed {
                    ScannerController(onScan: onScan, onFailure: { scannerFailed = true })
                        .overlay(alignment: .bottom) {
                            Text("Scan the code in Pi-hole Controls on your Mac.")
                                .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)).padding()
                        }
                } else {
                    ContentUnavailableView("Camera Unavailable", systemImage: "camera",
                        description: Text(checkedPermission
                            ? "Allow camera access in Settings and use a supported iPhone. QR scanning is unavailable in the simulator."
                            : "Checking camera access..."))
                }
            }
            .navigationTitle("Scan Pairing Code")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                guard !usesTestScanner else { return }
                if DataScannerViewController.isSupported {
                    permissionGranted = await AVCaptureDevice.requestAccess(for: .video)
                }
                checkedPermission = true
            }
        }
    }
}

private struct ScannerController: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    let onFailure: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan, onFailure: onFailure) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced, recognizesMultipleItems: false, isGuidanceEnabled: true, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        do { try scanner.startScanning() }
        catch { Task { @MainActor in onFailure() } }
        return scanner
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) { controller.stopScanning() }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onScan: (String) -> Void
        let onFailure: () -> Void
        var finished = false
        init(onScan: @escaping (String) -> Void, onFailure: @escaping () -> Void) {
            self.onScan = onScan
            self.onFailure = onFailure
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            onFailure()
        }
        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !finished else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue {
                    finished = true
                    scanner.stopScanning()
                    onScan(value)
                    break
                }
            }
        }
    }
}
