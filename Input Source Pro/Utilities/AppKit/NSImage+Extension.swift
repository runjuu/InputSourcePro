import AppKit

extension NSImage {
    func markTemplateIfGrayScaleOrPdf(url: URL? = nil) -> NSImage {
        let image = copy() as! NSImage

        if url?.pathExtension == "pdf" || isGrayScale() {
            image.isTemplate = true
        }

        return image
    }

    func isGrayScale() -> Bool {
        guard let imageRef = cgImage(),
              let colorSpace = imageRef.colorSpace
        else { return false }

        if colorSpace.model == .monochrome {
            return true
        }

        let width = imageRef.width
        let height = imageRef.height
        guard width > 0, height > 0 else { return false }

        let bytesPerRow = width * 4
        var pixelBuffer = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let context = CGContext(
            data: &pixelBuffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }

        context.draw(imageRef, in: CGRect(x: 0, y: 0, width: width, height: height))

        for pixelIndex in 0 ..< (width * height) {
            let offset = pixelIndex * 4
            let r = pixelBuffer[offset]
            let g = pixelBuffer[offset + 1]
            let b = pixelBuffer[offset + 2]

            if r != g || g != b {
                return false
            }
        }

        return true
    }

    func cgImage() -> CGImage? {
        var rect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
