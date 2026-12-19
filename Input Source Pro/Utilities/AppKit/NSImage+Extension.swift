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

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }

        context.draw(imageRef, in: CGRect(x: 0, y: 0, width: width, height: height))

        return withExtendedLifetime(context) {
            guard let data = context.data else { return false }
            let rawData = data.assumingMemoryBound(to: UInt8.self)
            let bytesPerRow = context.bytesPerRow

            for y in 0 ..< height {
                let rowStart = y * bytesPerRow
                for x in 0 ..< width {
                    let offset = rowStart + x * 4
                    let r = rawData[offset]
                    let g = rawData[offset + 1]
                    let b = rawData[offset + 2]

                    if r != g || g != b {
                        return false
                    }
                }
            }

            return true
        }
    }

    func cgImage() -> CGImage? {
        var rect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
