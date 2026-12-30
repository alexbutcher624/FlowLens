import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// Renders a crisp QR code using Core Image (built in, no dependency).
struct QRCodeView: View {
    let text: String
    var size: CGFloat = 140
    var tint: Color = .black

    var body: some View {
        Group {
            if let image = Self.makeImage(text) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                Image(systemName: "qrcode")
                    .font(.system(size: size * 0.6))
                    .foregroundStyle(FL.textTertiary)
                    .frame(width: size, height: size)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(FL.stroke, lineWidth: 1)
        )
        .accessibilityLabel("QR code for \(text)")
    }

    private static func makeImage(_ text: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        // Upscale so the code stays sharp at any point size.
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
