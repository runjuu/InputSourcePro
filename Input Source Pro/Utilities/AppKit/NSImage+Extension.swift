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

    /// Extracts the interior cutout glyph from a solid rounded-rectangle template badge
    /// (such as third-party IME menu bar icons like Squirrel) by flood-filling from
    /// a 1px transparent border and inverting the interior alpha channel.
    func extractBadgeCutoutGlyph() -> NSImage? {
        guard isTemplate, size.width > 0, size.height > 0 else { return nil }

        let targetMaxDim: CGFloat = 128
        let scale = targetMaxDim / max(size.width, size.height)
        let pixelWidth = max(1, Int(round(size.width * scale)))
        let pixelHeight = max(1, Int(round(size.height * scale)))
        let bufWidth = pixelWidth + 2
        let bufHeight = pixelHeight + 2
        let totalPixels = bufWidth * bufHeight
        let bytesPerRow = bufWidth * 4

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: bufWidth,
                  height: bufHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let dataPtr = ctx.data
        else { return nil }

        ctx.clear(CGRect(x: 0, y: 0, width: bufWidth, height: bufHeight))

        // Draw a non-template copy so AppKit does not apply appearance tinting.
        guard let nonTemplateCopy = copy() as? NSImage else { return nil }
        nonTemplateCopy.isTemplate = false

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        let prevCtx = NSGraphicsContext.current
        NSGraphicsContext.current = nsCtx
        nonTemplateCopy.draw(
            in: CGRect(x: 1, y: 1, width: pixelWidth, height: pixelHeight),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.current = prevCtx

        let pixels = dataPtr.bindMemory(to: UInt8.self, capacity: totalPixels * 4)

        var maxAlpha: UInt8 = 0
        for i in 0 ..< totalPixels {
            let base = i * 4
            let a = pixels[base + 3]
            if a > maxAlpha {
                maxAlpha = a
            }
            if a >= 32 {
                let r = Int(pixels[base])
                let g = Int(pixels[base + 1])
                let b = Int(pixels[base + 2])
                let maxDiff = max(abs(r - g), max(abs(g - b), abs(r - b)))
                if maxDiff > 12 {
                    return nil
                }
            }
        }

        guard maxAlpha >= 128 else { return nil }
        let solidThreshold = UInt8(max(128, Int(Double(maxAlpha) * 0.90)))

        // 4-connected BFS flood fill from (0, 0) in the 1px transparent border.
        var exterior = [Bool](repeating: false, count: totalPixels)
        var queue = [Int]()
        queue.reserveCapacity(totalPixels / 2)
        exterior[0] = true
        queue.append(0)

        var head = 0
        while head < queue.count {
            let idx = queue[head]
            head += 1
            let x = idx % bufWidth
            let y = idx / bufWidth

            if x > 0 {
                let n = idx - 1
                if !exterior[n] && pixels[n * 4 + 3] < solidThreshold {
                    exterior[n] = true
                    queue.append(n)
                }
            }
            if x + 1 < bufWidth {
                let n = idx + 1
                if !exterior[n] && pixels[n * 4 + 3] < solidThreshold {
                    exterior[n] = true
                    queue.append(n)
                }
            }
            if y > 0 {
                let n = idx - bufWidth
                if !exterior[n] && pixels[n * 4 + 3] < solidThreshold {
                    exterior[n] = true
                    queue.append(n)
                }
            }
            if y + 1 < bufHeight {
                let n = idx + bufWidth
                if !exterior[n] && pixels[n * 4 + 3] < solidThreshold {
                    exterior[n] = true
                    queue.append(n)
                }
            }
        }

        var nonExteriorCount = 0
        var cutoutCount = 0
        var badgeMinX = bufWidth
        var badgeMaxX = -1
        var badgeMinY = bufHeight
        var badgeMaxY = -1

        for y in 0 ..< bufHeight {
            let rowOffset = y * bufWidth
            for x in 0 ..< bufWidth {
                let idx = rowOffset + x
                if !exterior[idx] {
                    nonExteriorCount += 1
                    if pixels[idx * 4 + 3] < solidThreshold {
                        cutoutCount += 1
                    }
                    if x < badgeMinX { badgeMinX = x }
                    if x > badgeMaxX { badgeMaxX = x }
                    if y < badgeMinY { badgeMinY = y }
                    if y > badgeMaxY { badgeMaxY = y }
                }
            }
        }

        guard nonExteriorCount > 0, badgeMaxX >= badgeMinX, badgeMaxY >= badgeMinY else { return nil }

        let badgeWidth = badgeMaxX - badgeMinX + 1
        let badgeHeight = badgeMaxY - badgeMinY + 1
        guard badgeWidth >= 16, badgeHeight >= 16 else { return nil }

        let badgeAspect = Double(badgeWidth) / Double(badgeHeight)
        guard (0.65 ... 2.5).contains(badgeAspect) else { return nil }

        let rectangularity = Double(nonExteriorCount) / Double(badgeWidth * badgeHeight)
        guard rectangularity >= 0.82 else { return nil }

        let cutoutRatio = Double(cutoutCount) / Double(nonExteriorCount)
        guard (0.02 ... 0.65).contains(cutoutRatio) else { return nil }

        func isNearExterior(_ x: Int, _ y: Int, radius: Int = 2) -> Bool {
            let xStart = max(0, x - radius)
            let xEnd = min(bufWidth - 1, x + radius)
            let yStart = max(0, y - radius)
            let yEnd = min(bufHeight - 1, y + radius)
            for ny in yStart ... yEnd {
                let nRow = ny * bufWidth
                for nx in xStart ... xEnd {
                    if exterior[nRow + nx] {
                        return true
                    }
                }
            }
            return false
        }

        let maxAlphaInt = Int(maxAlpha)
        func invertedNormalizedAlpha(at idx: Int) -> UInt8 {
            let srcAlpha = Int(pixels[idx * 4 + 3])
            let rawInverted = max(0, maxAlphaInt - srcAlpha)
            return UInt8(min(255, (rawInverted * 255 + maxAlphaInt / 2) / maxAlphaInt))
        }

        var cutoutMinX = bufWidth
        var cutoutMaxX = -1
        var cutoutMinY = bufHeight
        var cutoutMaxY = -1

        for y in badgeMinY ... badgeMaxY {
            let rowOffset = y * bufWidth
            for x in badgeMinX ... badgeMaxX {
                let idx = rowOffset + x
                guard !exterior[idx], !isNearExterior(x, y) else { continue }
                if invertedNormalizedAlpha(at: idx) >= 32 {
                    if x < cutoutMinX { cutoutMinX = x }
                    if x > cutoutMaxX { cutoutMaxX = x }
                    if y < cutoutMinY { cutoutMinY = y }
                    if y > cutoutMaxY { cutoutMaxY = y }
                }
            }
        }

        guard cutoutMaxX >= cutoutMinX, cutoutMaxY >= cutoutMinY else { return nil }

        let minInset = max(2, Int(Double(min(badgeWidth, badgeHeight)) * 0.04))
        guard cutoutMinX - badgeMinX >= minInset,
              badgeMaxX - cutoutMaxX >= minInset,
              cutoutMinY - badgeMinY >= minInset,
              badgeMaxY - cutoutMaxY >= minInset
        else { return nil }

        let cutoutWidth = cutoutMaxX - cutoutMinX + 1
        let cutoutHeight = cutoutMaxY - cutoutMinY + 1
        let widthRatio = Double(cutoutWidth) / Double(badgeWidth)
        let heightRatio = Double(cutoutHeight) / Double(badgeHeight)
        guard (0.12 ... 0.92).contains(widthRatio),
              (0.18 ... 0.92).contains(heightRatio)
        else { return nil }

        let outBytesPerRow = cutoutWidth * 4
        guard let outCtx = CGContext(
            data: nil,
            width: cutoutWidth,
            height: cutoutHeight,
            bitsPerComponent: 8,
            bytesPerRow: outBytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ),
            let outPtr = outCtx.data
        else { return nil }

        let outPixels = outPtr.bindMemory(to: UInt8.self, capacity: cutoutWidth * cutoutHeight * 4)
        for cy in 0 ..< cutoutHeight {
            let srcY = cutoutMinY + cy
            let srcRow = srcY * bufWidth
            let dstRow = cy * cutoutWidth
            for cx in 0 ..< cutoutWidth {
                let srcX = cutoutMinX + cx
                let srcIdx = srcRow + srcX
                let dstBase = (dstRow + cx) * 4
                outPixels[dstBase] = 0
                outPixels[dstBase + 1] = 0
                outPixels[dstBase + 2] = 0
                if !exterior[srcIdx], !isNearExterior(srcX, srcY) {
                    outPixels[dstBase + 3] = invertedNormalizedAlpha(at: srcIdx)
                } else {
                    outPixels[dstBase + 3] = 0
                }
            }
        }

        guard let cgImage = outCtx.makeImage() else { return nil }
        let result = NSImage(
            cgImage: cgImage,
            size: NSSize(width: CGFloat(cutoutWidth) / scale, height: CGFloat(cutoutHeight) / scale)
        )
        result.isTemplate = true
        return result
    }
}
