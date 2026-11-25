import CoreImage.CIFilterBuiltins

enum PairingQRCode {
    static func image(for value: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        // Four white modules make a quiet zone; the view scales by whole modules.
        let extent = output.extent.insetBy(dx: -4, dy: -4)
        let image = output.composited(over: CIImage(color: .white).cropped(to: extent))
        return CIContext().createCGImage(image, from: extent)
    }
}
