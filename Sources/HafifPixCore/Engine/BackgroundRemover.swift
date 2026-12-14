import Foundation
import Vision
import CoreImage
import UniformTypeIdentifiers

/// Subject-from-background extraction using Apple's Vision framework —
/// the same on-device model behind "copy subject" in Photos and Preview.
/// Output is a PNG with alpha next to the original; sources are never touched.
public enum BackgroundRemover {
    private static let renderContext = CIContext(options: [.cacheIntermediates: false])

    public static func removeBackground(from url: URL, output: URL) throws {
        try Task.checkCancellation()
        guard let info = ImageIOCodec.info(of: url), info.withinBudget, info.frameCount == 1,
              let format = ImageFormat.detect(url: url), ContainerChecks.complete(url, format: format),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw RemovalError.renderFailed
        }

        // Graphics/screenshots/logos sit on a uniform background: flood-fill
        // beats any ML model there (crisp edges, keeps enclosed regions).
        // Photos have varied borders: Vision's subject-lift model handles those.
        let result: CGImage
        let probe = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 96,
        ] as CFDictionary)
        let likelyPhoto = probe.flatMap { sample -> Bool? in
            guard sample.width > 8 && sample.height > 8,
                  let buffer = CGContext(data: nil, width: sample.width, height: sample.height, bitsPerComponent: 8,
                                         bytesPerRow: sample.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = buffer.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            buffer.draw(sample, in: CGRect(x: 0, y: 0, width: sample.width, height: sample.height))
            let corners = [0, sample.width - 1, sample.width * (sample.height - 1), sample.width * sample.height - 1]
            return (0..<3).contains { c in
                let values = corners.map { Int(data[$0 * 4 + c]) }
                return values.max()! - values.min()! > 70
            }
        } ?? false
        if !likelyPhoto, info.orientation == 1,
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
           let flat = try flatBackgroundRemoval(of: image) {
            result = flat
        } else {
            result = try visionRemoval(of: url)
        }

        try Task.checkCancellation()
        try ImageIOCodec.encode(images: [result], to: .png, quality: 100, output: output)
        guard ImageIOCodec.verifyDecodable(output) else {
            throw RemovalError.renderFailed
        }
    }

    private static func visionRemoval(of url: URL) throws -> CGImage {
        let handler = VNImageRequestHandler(url: url)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])

        guard let observation = request.results?.first,
              !observation.allInstances.isEmpty else {
            throw RemovalError.noSubjectFound
        }

        let buffer = try observation.generateMaskedImage(
            ofInstances: observation.allInstances,
            from: handler,
            croppedToInstancesExtent: false
        )

        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = renderContext.createCGImage(ciImage, from: ciImage.extent) else {
            throw RemovalError.renderFailed
        }
        return cgImage
    }

    // MARK: - Flat background (flood fill)

    /// Returns nil when the border isn't uniform enough (defer to Vision).
    private static func flatBackgroundRemoval(of image: CGImage) throws -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 2, height > 2, width * height <= 64_000_000 else { return nil }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let data = context.data else { return nil }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        @inline(__always) func offset(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }

        if [0, width - 1, width * (height - 1), width * height - 1].allSatisfy({ pixels[$0 * 4 + 3] == 0 }) {
            guard (0..<(width * height)).contains(where: { pixels[$0 * 4 + 3] != 0 }) else {
                throw RemovalError.noSubjectFound
            }
            return image
        }

        // Flat background test: all four corners agree on one color.
        // (Subjects often touch the edges; corners are the reliable signal.)
        func cornerAverage(_ cx: Int, _ cy: Int) -> (Int, Int, Int) {
            var r = 0, g = 0, b = 0
            for dy in 0..<3 {
                for dx in 0..<3 {
                    let o = offset(cx + dx, cy + dy)
                    r += Int(pixels[o]); g += Int(pixels[o + 1]); b += Int(pixels[o + 2])
                }
            }
            return (r / 9, g / 9, b / 9)
        }
        let corners = [
            cornerAverage(0, 0),
            cornerAverage(width - 3, 0),
            cornerAverage(0, height - 3),
            cornerAverage(width - 3, height - 3),
        ]
        for a in corners {
            for b in corners {
                if abs(a.0 - b.0) > 16 || abs(a.1 - b.1) > 16 || abs(a.2 - b.2) > 16 {
                    return nil // corners disagree: not a flat background, use Vision
                }
            }
        }
        let bgR = corners.reduce(0) { $0 + $1.0 } / 4
        let bgG = corners.reduce(0) { $0 + $1.1 } / 4
        let bgB = corners.reduce(0) { $0 + $1.2 } / 4

        let tolerance = 30 * 30 * 3
        @inline(__always) func distance(_ o: Int) -> Int {
            let dr = Int(pixels[o]) - bgR
            let dg = Int(pixels[o + 1]) - bgG
            let db = Int(pixels[o + 2]) - bgB
            return dr * dr + dg * dg + db * db
        }

        // Reuse one byte per pixel across flood fill, component cleanup and the two edge passes.
        enum Pixel: UInt8 { case unknown, removed, subject, innerEdge, outerEdge }
        var mask = [Pixel](repeating: .unknown, count: width * height)
        var queue = [Int32]()
        queue.reserveCapacity(2 * (width + height))

        @inline(__always) func enqueue(_ index: Int, background: Bool) {
            guard mask[index] == .unknown, !background || distance(index * 4) < tolerance else { return }
            mask[index] = background ? .removed : .subject
            queue.append(Int32(index))
        }
        @inline(__always) func expand(_ index: Int, background: Bool) {
            let x = index % width
            if x > 0 { enqueue(index - 1, background: background) }
            if x + 1 < width { enqueue(index + 1, background: background) }
            if index >= width { enqueue(index - width, background: background) }
            if index + width < mask.count { enqueue(index + width, background: background) }
        }
        for x in 0..<width {
            enqueue(x, background: true)
            enqueue((height - 1) * width + x, background: true)
        }
        for y in 0..<height {
            enqueue(y * width, background: true)
            enqueue(y * width + width - 1, background: true)
        }

        let maxSpeck = max(64, mask.count / 2000)
        func fill(background: Bool) throws {
            var head = 0
            var nearBackground = 0
            var large = background
            while head < queue.count {
                let index = Int(queue[head])
                head += 1
                if !large && distance(index * 4) < tolerance * 6 { nearBackground += 1 }
                expand(index, background: background)
                if queue.count >= maxSpeck { large = true }
                // Only a small island needs its full list of pixels for possible removal.
                if head == 65536 {
                    try Task.checkCancellation()
                    queue.removeFirst(head)
                    head = 0
                }
            }
            if !large && nearBackground * 5 > queue.count * 3 {
                for index in queue { mask[Int(index)] = .removed }
            }
            queue.removeAll(keepingCapacity: true)
        }
        try fill(background: true)
        for start in mask.indices where mask[start] == .unknown {
            enqueue(start, background: false)
            try fill(background: false)
        }
        guard mask.contains(.subject) else { throw RemovalError.noSubjectFound }

        // Each pass only reads the previous label, so no second mask is needed.
        for (source, target) in [(Pixel.removed, Pixel.innerEdge), (.innerEdge, .outerEdge)] {
            try Task.checkCancellation()
            for index in mask.indices where mask[index] == .subject {
                let x = index % width, y = index / width
                inner: for dy in -1...1 {
                    for dx in -1...1 where dx != 0 || dy != 0 {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                        if mask[ny * width + nx] == source {
                            mask[index] = target
                            break inner
                        }
                    }
                }
            }
        }

        // Apply mask. Band pixels get color decontamination: un-blend the
        // background share (t) out of the pixel instead of just fading it —
        // this is what kills the white fringe line on the rim.
        for index in 0..<(width * height) {
            let o = index * 4
            if mask[index] == .removed {
                pixels[o] = 0; pixels[o + 1] = 0; pixels[o + 2] = 0; pixels[o + 3] = 0
            } else if mask[index] != .subject {
                let d = (Double(distance(o)) / 3.0).squareRoot()
                let bgShare = max(0.0, 1.0 - d / 170.0)
                if bgShare >= 0.999 {
                    pixels[o] = 0; pixels[o + 1] = 0; pixels[o + 2] = 0; pixels[o + 3] = 0
                    continue
                }
                let alpha = 1.0 - bgShare
                // Premultiplied space: observed = subject*alpha + bg*bgShare,
                // so subtracting bg*bgShare leaves the premultiplied subject.
                pixels[o] = UInt8(max(0.0, Double(pixels[o]) - Double(bgR) * bgShare))
                pixels[o + 1] = UInt8(max(0.0, Double(pixels[o + 1]) - Double(bgG) * bgShare))
                pixels[o + 2] = UInt8(max(0.0, Double(pixels[o + 2]) - Double(bgB) * bgShare))
                pixels[o + 3] = UInt8(alpha * 255)
            }
        }

        return context.makeImage()
    }

    public enum RemovalError: Error, LocalizedError {
        case noSubjectFound
        case renderFailed

        public var errorDescription: String? {
            switch self {
            case .noSubjectFound: LC("No subject found in the image")
            case .renderFailed: LC("Could not render the extracted subject")
            }
        }
    }
}
