import CoreImage
import PiHoleKit
import Testing
@testable import PiHoleControls

@MainActor
struct PairingQRCodeTests {
    @Test(arguments: [32, 512])
    func renderedCodeDecodesToOriginalConfiguration(tokenLength: Int) throws {
        let now = Date()
        let original = try PairingConfiguration(name: "Home Pi", host: "https://pi.example.ts.net:8443",
            token: String(repeating: "a", count: tokenLength), allowSelfSignedCert: false, now: now)
        let cgImage = try #require(PairingQRCode.image(for: original.encodedString()))
        let scale = max(1, 224 / cgImage.width)
        let image = CIImage(cgImage: cgImage).transformed(by: CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
        let detector = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(), options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let decoded = try #require((detector.features(in: image).first as? CIQRCodeFeature)?.messageString)
        #expect(try PairingConfiguration.decode(decoded, now: now) == original)
    }
}
