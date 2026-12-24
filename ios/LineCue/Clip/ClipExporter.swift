import AVFoundation
import CoreImage
import CoreText
import Foundation
import UIKit

struct ClipExportRequest: Sendable {
    let audioURL: URL
    let cues: [Cue]
    let startSec: Double
    let endSec: Double
    let bookTitle: String
    let chapterTitle: String
    let coverImage: CGImage?
    let tintRed: CGFloat
    let tintGreen: CGFloat
    let tintBlue: CGFloat

    init(
        audioURL: URL,
        cues: [Cue],
        startSec: Double,
        endSec: Double,
        bookTitle: String,
        chapterTitle: String,
        coverImage: UIImage?,
        tintColor: UIColor
    ) {
        self.audioURL = audioURL
        self.cues = cues
        self.startSec = startSec
        self.endSec = endSec
        self.bookTitle = bookTitle
        self.chapterTitle = chapterTitle
        self.coverImage = coverImage?.cgImage
        var r: CGFloat = 0.25, g: CGFloat = 0.25, b: CGFloat = 0.35, a: CGFloat = 1
        tintColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.tintRed = r
        self.tintGreen = g
        self.tintBlue = b
    }
}

enum ClipExportError: LocalizedError {
    case invalidRange
    case missingAudioTrack
    case writerSetupFailed
    case pixelBufferFailed
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidRange: "录制片段太短，请多录一两秒再结束。"
        case .missingAudioTrack: "未找到本章音频轨道，暂时无法生成视频。"
        case .writerSetupFailed: "视频编码器初始化失败。"
        case .pixelBufferFailed: "渲染视频帧时内存不足。"
        case .exportFailed(let detail): "生成视频失败：\(detail)"
        }
    }
}

enum ClipExporter {
    // 3:4 Full HD portrait (crisp on 3x Retina iPhones and ideal for X / WeChat / Xiaohongshu)
    static let videoWidth = 1080
    static let videoHeight = 1440
    static let fps: Int32 = 30
    static let minDurationSec: Double = 0.8
    static let maxDurationSec: Double = 120.0

    static func clipsDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "LineCueClips", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func cleanupOldClips(keeping activeURL: URL? = nil) {
        guard let dir = try? clipsDirectory(),
              let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items where item != activeURL {
            try? FileManager.default.removeItem(at: item)
        }
    }

    static func export(_ request: ClipExportRequest) async throws -> URL {
        let rawDuration = request.endSec - request.startSec
        guard rawDuration >= minDurationSec, !request.cues.isEmpty else {
            throw ClipExportError.invalidRange
        }
        let duration = min(rawDuration, maxDurationSec)
        let clampedEnd = request.startSec + duration

        let dir = try clipsDirectory()
        let videoOnlyURL = dir.appending(path: "video-\(UUID().uuidString).mp4")
        let outputURL = dir.appending(path: "linecue-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: videoOnlyURL) }

        let totalFrames = max(1, Int(ceil(duration * Double(fps))))
        let audioEnvelope = await extractAudioEnvelope(
            audioURL: request.audioURL,
            startSec: request.startSec,
            duration: duration,
            frameCount: totalFrames
        )

        try await Task.detached(priority: .userInitiated) {
            try renderVideoOnly(
                request: request,
                duration: duration,
                totalFrames: totalFrames,
                audioEnvelope: audioEnvelope,
                to: videoOnlyURL
            )
        }.value

        try await muxVideo(videoOnlyURL, withAudio: request.audioURL, startSec: request.startSec, endSec: clampedEnd, to: outputURL)
        return outputURL
    }

    // MARK: - Audio Envelope Extraction (Real Voice-Synced Waveform)

    private static func extractAudioEnvelope(
        audioURL: URL,
        startSec: Double,
        duration: Double,
        frameCount: Int
    ) async -> [Float] {
        let fallback = [Float](repeating: 0.45, count: frameCount)
        do {
            let asset = AVURLAsset(url: audioURL)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                return fallback
            }
            let reader = try AVAssetReader(asset: asset)
            let range = CMTimeRange(
                start: CMTime(seconds: max(0, startSec), preferredTimescale: 24_000),
                duration: CMTime(seconds: duration, preferredTimescale: 24_000)
            )
            reader.timeRange = range
            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 12_000,
                AVNumberOfChannelsKey: 1
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return fallback }
            reader.add(output)
            guard reader.startReading() else { return fallback }

            let samplesPerFrame = max(1, Int(12_000 / Double(fps)))
            var levels = [Float]()
            levels.reserveCapacity(frameCount)
            var sumSq: Double = 0
            var count = 0

            while let sampleBuffer = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
                var length = 0
                var dataPointer: UnsafeMutablePointer<Int8>?
                guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer) == kCMBlockBufferNoErr,
                      let base = dataPointer else { continue }

                let floatCount = length / MemoryLayout<Float>.size
                let floats = UnsafeRawPointer(base).bindMemory(to: Float.self, capacity: floatCount)
                for i in 0..<floatCount {
                    let s = Double(floats[i])
                    sumSq += s * s
                    count += 1
                    if count >= samplesPerFrame {
                        let rms = Float(sqrt(sumSq / Double(count)))
                        levels.append(rms)
                        sumSq = 0
                        count = 0
                        if levels.count >= frameCount { break }
                    }
                }
                if levels.count >= frameCount { break }
            }

            if count > 0 && levels.count < frameCount {
                levels.append(Float(sqrt(sumSq / Double(count))))
            }
            guard !levels.isEmpty else { return fallback }

            // Normalize & gently smooth envelope so bars dance organically without jitter
            let peak = max(0.06, levels.max() ?? 0.2)
            var normalized = [Float](repeating: 0.15, count: frameCount)
            var smoothed: Float = 0.2
            for i in 0..<frameCount {
                let raw = i < levels.count ? levels[i] : 0
                let scaled = min(1.0, pow(raw / peak, 0.72))
                smoothed = smoothed * 0.52 + scaled * 0.48
                normalized[i] = smoothed
            }
            return normalized
        } catch {
            return fallback
        }
    }

    // MARK: - Video Rendering (Style A: Apple Music Lyrical Glow @ 1080x1440)

    private struct RenderedCue {
        let cueIndex: Int
        let cue: Cue
        let rowTop: CGFloat
        let rowHeight: CGFloat
        let sharpImage: CGImage
        let blurredImage: CGImage
        let imagePadding: CGFloat
    }

    private static func renderVideoOnly(
        request: ClipExportRequest,
        duration: Double,
        totalFrames: Int,
        audioEnvelope: [Float],
        to url: URL
    ) throws {
        let width = videoWidth
        let height = videoHeight
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        // Layout metrics for 1080 x 1440 Style A
        let headerBottomY: CGFloat = 232
        let footerTopY: CGFloat = 1326
        let transcriptRegionHeight = footerTopY - headerBottomY // 1094 px

        guard let backgroundImage = makeBackgroundWithChrome(
            width: width, height: height,
            request: request,
            footerTopY: footerTopY,
            colorSpace: colorSpace
        ),
        let fadeMaskImage = makeTranscriptFadeMask(
            width: width, height: height,
            topY: headerBottomY, bottomY: footerTopY,
            colorSpace: colorSpace
        ) else {
            throw ClipExportError.writerSetupFailed
        }

        let startAnchor = anchorIndex(in: request.cues, at: request.startSec)
        let endAnchor = anchorIndex(in: request.cues, at: request.startSec + duration)
        let lo = max(0, startAnchor - 2)
        let hi = min(request.cues.count - 1, endAnchor + 6)
        let renderedCues = prerenderCues(
            cues: request.cues, range: lo...hi,
            canvasWidth: CGFloat(width), colorSpace: colorSpace
        )

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 9_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: Int(fps)
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelAttrs
        )

        guard writer.canAdd(input) else { throw ClipExportError.writerSetupFailed }
        writer.add(input)
        guard writer.startWriting() else {
            throw ClipExportError.exportFailed(writer.error?.localizedDescription ?? "无法写入视频")
        }
        writer.startSession(atSourceTime: .zero)

        guard let pool = adaptor.pixelBufferPool else {
            throw ClipExportError.pixelBufferFailed
        }

        // Accent color for top-right live audio waveform bars
        let accentColor = brightenTint(r: request.tintRed, g: request.tintGreen, b: request.tintBlue)
        let transcriptTopAnchor = headerBottomY + transcriptRegionHeight * 0.12
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        var cueLookup: [Int: RenderedCue] = [:]
        for rc in renderedCues { cueLookup[rc.cueIndex] = rc }

        var previousTargetIdx = startAnchor
        var transitionFromY = cueLookup[startAnchor]?.rowTop ?? 0
        var transitionToY = transitionFromY
        var transitionStartTime = request.startSec
        var transitionDuration: Double = 0

        for frameIndex in 0..<totalFrames {
            try Task.checkCancellation()

            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.004)
            }

            let t = request.startSec + Double(frameIndex) / Double(fps)
            let pair = Playback.cuePair(in: request.cues, at: t)
            let targetIdx = anchorIndex(in: request.cues, at: t)

            if targetIdx != previousTargetIdx {
                let currentY = interpolatedY(
                    from: transitionFromY, to: transitionToY,
                    at: t, start: transitionStartTime, duration: transitionDuration
                )
                transitionFromY = currentY
                transitionToY = cueLookup[targetIdx]?.rowTop ?? currentY
                transitionStartTime = t
                let cueLen = max(0.25, request.cues[targetIdx].endSec - request.cues[targetIdx].startSec)
                transitionDuration = min(0.46, cueLen * 0.65)
                previousTargetIdx = targetIdx
            }

            let scrollY = interpolatedY(
                from: transitionFromY, to: transitionToY,
                at: t, start: transitionStartTime, duration: transitionDuration
            )

            var pixelBuffer: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
            guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
                throw ClipExportError.pixelBufferFailed
            }

            let voiceEnergy = frameIndex < audioEnvelope.count ? audioEnvelope[frameIndex] : 0.35

            autoreleasepool {
                CVPixelBufferLockBaseAddress(buffer, [])
                defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

                guard let baseAddress = CVPixelBufferGetBaseAddress(buffer),
                      let ctx = CGContext(
                        data: baseAddress,
                        width: width,
                        height: height,
                        bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                        space: colorSpace,
                        bitmapInfo: bitmapInfo
                      ) else { return }

                ctx.interpolationQuality = .high
                ctx.setAllowsAntialiasing(true)
                ctx.setShouldAntialias(true)

                let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
                ctx.draw(backgroundImage, in: fullRect)

                // Draw animated top-right voice waveform pill
                drawWaveformPill(
                    in: ctx,
                    canvasWidth: CGFloat(width),
                    canvasHeight: CGFloat(height),
                    time: Double(frameIndex) / Double(fps),
                    energy: voiceEnergy,
                    speaking: pair.highlight != nil,
                    accent: accentColor,
                    colorSpace: colorSpace
                )

                // Draw scrolling sentences inside transcript viewport with vertical fade mask
                ctx.saveGState()
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)

                let activeElapsed = max(0, t - transitionStartTime)
                let brightenProgress = transitionDuration > 0
                    ? min(1.0, activeElapsed / max(0.18, transitionDuration * 0.7))
                    : 1.0

                for rc in renderedCues {
                    let topY = transcriptTopAnchor + rc.rowTop - scrollY
                    if topY + rc.rowHeight < headerBottomY - 60 || topY > footerTopY + 60 { continue }

                    let distance = rc.cueIndex - targetIdx
                    let isSelected = (pair.highlight?.id == rc.cue.id)
                    let imageToDraw: CGImage
                    let alpha: CGFloat

                    if distance == 0 {
                        imageToDraw = rc.sharpImage
                        let targetAlpha: CGFloat = isSelected ? 1.0 : 0.84
                        alpha = 0.68 + (targetAlpha - 0.68) * CGFloat(brightenProgress)
                    } else {
                        imageToDraw = rc.blurredImage
                        let depth = min(abs(distance), 4)
                        let base = 0.54 - 0.10 * Double(depth) - (distance < 0 ? 0.08 : 0)
                        alpha = CGFloat(max(0.14, base))
                    }

                    let drawW = CGFloat(imageToDraw.width)
                    let drawH = CGFloat(imageToDraw.height)
                    // Snap Y to integer pixels to prevent bilinear softening on sharp text strokes
                    let cgY = round(CGFloat(height) - (topY - rc.imagePadding) - drawH)
                    let drawRect = CGRect(x: round(-rc.imagePadding), y: cgY, width: drawW, height: drawH)

                    ctx.saveGState()
                    ctx.setAlpha(alpha)
                    ctx.draw(imageToDraw, in: drawRect)
                    ctx.restoreGState()
                }

                ctx.setBlendMode(.destinationIn)
                ctx.draw(fadeMaskImage, in: fullRect)
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }

            let pts = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
            if !adaptor.append(buffer, withPresentationTime: pts) {
                throw ClipExportError.exportFailed(writer.error?.localizedDescription ?? "写入视频帧失败")
            }
        }

        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        semaphore.wait()

        if writer.status != .completed {
            throw ClipExportError.exportFailed(writer.error?.localizedDescription ?? "视频写入未完成")
        }
    }

    // MARK: - Top-Right Live Audio Waveform Pill

    private static func drawWaveformPill(
        in ctx: CGContext,
        canvasWidth: CGFloat,
        canvasHeight: CGFloat,
        time: Double,
        energy: Float,
        speaking: Bool,
        accent: (r: CGFloat, g: CGFloat, b: CGFloat),
        colorSpace: CGColorSpace
    ) {
        let pillW: CGFloat = 114
        let pillH: CGFloat = 54
        let topLeftX = canvasWidth - 68 - pillW
        let topLeftY: CGFloat = 104
        let pillRect = CGRect(x: topLeftX, y: canvasHeight - topLeftY - pillH, width: pillW, height: pillH)

        ctx.saveGState()
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)
        ctx.addPath(pillPath)
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.12])!)
        ctx.fillPath()

        ctx.addPath(pillPath)
        ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.14])!)
        ctx.setLineWidth(1.5)
        ctx.strokePath()

        // 5 vertical bars dancing with voice RMS energy + gentle harmonic phases
        let barCount = 5
        let barW: CGFloat = 6
        let gap: CGFloat = 8
        let totalBarsW = CGFloat(barCount) * barW + CGFloat(barCount - 1) * gap
        let startX = pillRect.midX - totalBarsW / 2
        let maxBarH: CGFloat = 28
        let minBarH: CGFloat = 6
        let phases: [Double] = [0.0, 1.35, 2.6, 0.85, 2.05]
        let freqs: [Double] = [7.4, 9.2, 11.0, 8.3, 6.8]
        let shapeWeights: [CGFloat] = [0.68, 0.92, 1.0, 0.88, 0.65]
        let activeScale: CGFloat = speaking ? CGFloat(max(0.28, energy)) : CGFloat(max(0.14, energy * 0.55))

        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [accent.r, accent.g, accent.b, 0.96])!)
        for i in 0..<barCount {
            let wave = CGFloat(0.5 + 0.5 * sin(time * freqs[i] + phases[i]))
            let normalized = min(1.0, activeScale * shapeWeights[i] * (0.48 + 0.68 * wave))
            let barH = round(minBarH + (maxBarH - minBarH) * normalized)
            let bx = round(startX + CGFloat(i) * (barW + gap))
            let by = round(pillRect.midY - barH / 2)
            let barRect = CGRect(x: bx, y: by, width: barW, height: barH)
            let barPath = CGPath(roundedRect: barRect, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil)
            ctx.addPath(barPath)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    // MARK: - Background, Book Header, Footer & Film Grain

    private static func makeBackgroundWithChrome(
        width: Int,
        height: Int,
        request: ClipExportRequest,
        footerTopY: CGFloat,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace, bitmapInfo: bitmapInfo
        ) else { return nil }

        let w = CGFloat(width)
        let h = CGFloat(height)
        let fullRect = CGRect(x: 0, y: 0, width: w, height: h)

        // 1. Deep charcoal base
        ctx.setFillColor(red: 0.043, green: 0.043, blue: 0.062, alpha: 1.0)
        ctx.fill(fullRect)

        // 2. Book-tinted top-left radial glow
        let tintColors = [
            CGColor(colorSpace: colorSpace, components: [request.tintRed, request.tintGreen, request.tintBlue, 0.84])!,
            CGColor(colorSpace: colorSpace, components: [request.tintRed, request.tintGreen, request.tintBlue, 0.30])!,
            CGColor(colorSpace: colorSpace, components: [request.tintRed, request.tintGreen, request.tintBlue, 0.0])!
        ] as CFArray
        if let radial = CGGradient(colorsSpace: colorSpace, colors: tintColors, locations: [0, 0.45, 1]) {
            let center = CGPoint(x: w * 0.22, y: h * 0.84)
            ctx.drawRadialGradient(
                radial,
                startCenter: center, startRadius: 0,
                endCenter: center, endRadius: max(w, h) * 0.95,
                options: [.drawsAfterEndLocation]
            )
        }

        // 3. Vertical dark veil
        let veilColors = [
            CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.14])!,
            CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.34])!,
            CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.78])!
        ] as CFArray
        if let linear = CGGradient(colorsSpace: colorSpace, colors: veilColors, locations: [0, 0.55, 1]) {
            ctx.drawLinearGradient(linear, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])
        }

        // 4. Subtle deterministic film grain (eliminates H.264 banding on dark gradients)
        if let data = ctx.data {
            let bytes = data.assumingMemoryBound(to: UInt8.self)
            let pixelCount = width * height
            var seed: UInt32 = 0x5EED_C0DE
            for i in 0..<pixelCount {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Int((seed >> 24) & 0x07) - 3 // [-3, +4] micro-dither
                let offset = i * 4
                bytes[offset] = UInt8(clamping: Int(bytes[offset]) + noise)
                bytes[offset + 1] = UInt8(clamping: Int(bytes[offset + 1]) + noise)
                bytes[offset + 2] = UInt8(clamping: Int(bytes[offset + 2]) + noise)
            }
        }

        // 5. Top Book Header (Mini Cover + Book Title + Chapter Title)
        let sidePad: CGFloat = 68
        let coverW: CGFloat = 88
        let coverH: CGFloat = 118
        let coverTopY: CGFloat = 72
        let coverRect = CGRect(x: sidePad, y: h - coverTopY - coverH, width: coverW, height: coverH)

        drawMiniCover(in: ctx, rect: coverRect, request: request, colorSpace: colorSpace)

        let textLeftX = sidePad + coverW + 26
        let textRightLimit = w - sidePad - 134 // leave room for top-right waveform pill
        let titleMaxW = max(120, textRightLimit - textLeftX)

        drawSingleLineText(
            request.bookTitle,
            in: ctx,
            x: textLeftX,
            topY: coverTopY + 20,
            maxWidth: titleMaxW,
            fontSize: 34,
            weight: .semibold,
            color: UIColor.white,
            canvasHeight: h
        )
        drawSingleLineText(
            request.chapterTitle,
            in: ctx,
            x: textLeftX,
            topY: coverTopY + 68,
            maxWidth: titleMaxW,
            fontSize: 25,
            weight: .regular,
            color: UIColor.white.withAlphaComponent(0.65),
            canvasHeight: h
        )

        // Subtle divider line under header
        ctx.saveGState()
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.10])!)
        ctx.fill(CGRect(x: sidePad, y: h - 220, width: w - sidePad * 2, height: 1.5))
        ctx.restoreGState()

        // 6. Clean Bottom Footer (No redundant progress bar!)
        let footerY = footerTopY + 34
        drawSingleLineText(
            "《\(request.bookTitle)》",
            in: ctx,
            x: sidePad,
            topY: footerY,
            maxWidth: (w - sidePad * 2) * 0.62,
            fontSize: 24,
            weight: .medium,
            color: UIColor.white.withAlphaComponent(0.54),
            canvasHeight: h
        )
        drawSingleLineText(
            "随句 LineCue",
            in: ctx,
            x: sidePad,
            topY: footerY,
            maxWidth: w - sidePad * 2,
            fontSize: 24,
            weight: .medium,
            color: UIColor.white.withAlphaComponent(0.54),
            canvasHeight: h,
            alignment: .right
        )

        return ctx.makeImage()
    }

    private static func drawMiniCover(
        in ctx: CGContext,
        rect: CGRect,
        request: ClipExportRequest,
        colorSpace: CGColorSpace
    ) {
        ctx.saveGState()
        let cornerRadius: CGFloat = 14
        let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        // Drop shadow behind mini cover
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.55])!)
        ctx.addPath(path)
        ctx.setFillColor(red: request.tintRed, green: request.tintGreen, blue: request.tintBlue, alpha: 1)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        ctx.addPath(path)
        ctx.clip()

        if let cover = request.coverImage {
            // Aspect-fill crop
            let imgW = CGFloat(cover.width)
            let imgH = CGFloat(cover.height)
            let scale = max(rect.width / max(1, imgW), rect.height / max(1, imgH))
            let drawW = imgW * scale
            let drawH = imgH * scale
            let drawRect = CGRect(
                x: rect.midX - drawW / 2,
                y: rect.midY - drawH / 2,
                width: drawW,
                height: drawH
            )
            ctx.interpolationQuality = .high
            ctx.draw(cover, in: drawRect)
        } else {
            // Refined fallback typographic mini cover
            let bright = brightenTint(r: request.tintRed, g: request.tintGreen, b: request.tintBlue)
            let gradColors = [
                CGColor(colorSpace: colorSpace, components: [bright.r, bright.g, bright.b, 1])!,
                CGColor(colorSpace: colorSpace, components: [request.tintRed * 0.45, request.tintGreen * 0.45, request.tintBlue * 0.45, 1])!
            ] as CFArray
            if let grad = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0, 1]) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: rect.minX, y: rect.maxY),
                    end: CGPoint(x: rect.maxX, y: rect.minY),
                    options: []
                )
            }
            let shortTitle = String(request.bookTitle.prefix(4))
            let font = UIFont.systemFont(ofSize: 20, weight: .bold)
            let attr = NSAttributedString(string: shortTitle, attributes: [
                .font: font,
                .foregroundColor: UIColor.white.withAlphaComponent(0.92).cgColor
            ])
            let framesetter = CTFramesetterCreateWithAttributedString(attr)
            let textBox = rect.insetBy(dx: 10, dy: 14)
            let ctFrame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attr.length), CGPath(rect: textBox, transform: nil), nil)
            CTFrameDraw(ctFrame, ctx)
        }

        // Subtle book spine sheen matching BookCover.swift
        let spineRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width * 0.1, height: rect.height)
        let spineColors = [
            CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.22])!,
            CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.18])!,
            CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0])!
        ] as CFArray
        if let spine = CGGradient(colorsSpace: colorSpace, colors: spineColors, locations: [0, 0.5, 1]) {
            ctx.drawLinearGradient(
                spine,
                start: CGPoint(x: spineRect.minX, y: spineRect.midY),
                end: CGPoint(x: spineRect.maxX, y: spineRect.midY),
                options: []
            )
        }

        // Subtle border highlight
        ctx.resetClip()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.18])!)
        ctx.setLineWidth(1.5)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawSingleLineText(
        _ text: String,
        in ctx: CGContext,
        x: CGFloat,
        topY: CGFloat,
        maxWidth: CGFloat,
        fontSize: CGFloat,
        weight: UIFont.Weight,
        color: UIColor,
        canvasHeight: CGFloat,
        alignment: NSTextAlignment = .left
    ) {
        let font = UIFont.systemFont(ofSize: fontSize, weight: weight)
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail

        let attr = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color.cgColor,
            .paragraphStyle: style
        ])
        let line = CTLineCreateWithAttributedString(attr)
        let token = NSAttributedString(string: "…", attributes: [.font: font, .foregroundColor: color.cgColor])
        let truncationToken = CTLineCreateWithAttributedString(token)
        let drawnLine = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, truncationToken) ?? line

        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(drawnLine, &ascent, &descent, &leading))
        let drawX: CGFloat
        switch alignment {
        case .right:
            drawX = round(x + max(0, maxWidth - lineWidth))
        case .center:
            drawX = round(x + max(0, (maxWidth - lineWidth) / 2))
        default:
            drawX = round(x)
        }
        let baselineY = round(canvasHeight - topY - ascent)

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: drawX, y: baselineY)
        CTLineDraw(drawnLine, ctx)
        ctx.restoreGState()
    }

    private static func makeTranscriptFadeMask(
        width: Int,
        height: Int,
        topY: CGFloat,
        bottomY: CGFloat,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace, bitmapInfo: bitmapInfo
        ) else { return nil }

        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))

        let regionH = bottomY - topY
        let cgTop = CGFloat(height) - topY
        let cgBottom = CGFloat(height) - bottomY
        let colors = [
            CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0])!,
            CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!,
            CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!,
            CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0])!
        ] as CFArray
        if regionH > 0, let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 0.11, 0.78, 1]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: cgTop),
                end: CGPoint(x: 0, y: cgBottom),
                options: []
            )
        }
        return ctx.makeImage()
    }

    private static func brightenTint(r: CGFloat, g: CGFloat, b: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let color = UIColor(red: r, green: g, blue: b, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 1
        color.getHue(&h, saturation: &s, brightness: &br, alpha: &a)
        let lifted = UIColor(hue: h, saturation: min(0.82, max(0.35, s * 0.92)), brightness: min(0.98, max(0.76, br * 1.45)), alpha: 1)
        var nr: CGFloat = r, ng: CGFloat = g, nb: CGFloat = b
        lifted.getRed(&nr, green: &ng, blue: &nb, alpha: &a)
        return (nr, ng, nb)
    }

    // MARK: - Cue Layout & High-DPI Pre-rendering

    private static func interpolatedY(from: CGFloat, to: CGFloat, at t: Double, start: Double, duration: Double) -> CGFloat {
        guard duration > 0 else { return to }
        let linear = min(1.0, max(0.0, (t - start) / duration))
        let eased = 1.0 - pow(1.0 - linear, 3.0)
        return from + (to - from) * CGFloat(eased)
    }

    private static func anchorIndex(in cues: [Cue], at time: Double) -> Int {
        var lo = 0, hi = cues.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if cues[mid].startSec <= time { lo = mid + 1 } else { hi = mid }
        }
        return max(0, lo - 1)
    }

    private static func prerenderCues(
        cues: [Cue],
        range: ClosedRange<Int>,
        canvasWidth: CGFloat,
        colorSpace: CGColorSpace
    ) -> [RenderedCue] {
        // Crisp native-scale bold Chinese typography at 1080px width (~13 chars/line)
        let fontSize: CGFloat = 64
        let uiFont = UIFont.systemFont(ofSize: fontSize, weight: .bold)
        let sideInset: CGFloat = 68
        let verticalPad: CGFloat = 32
        let blurPad: CGFloat = 24
        let textWidth = canvasWidth - sideInset * 2
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        var result: [RenderedCue] = []
        var cursorY: CGFloat = 0

        for idx in range {
            let cue = cues[idx]
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineSpacing = fontSize * 0.24
            paragraphStyle.alignment = .left
            paragraphStyle.lineBreakMode = .byWordWrapping

            let attrs: [NSAttributedString.Key: Any] = [
                .font: uiFont,
                .foregroundColor: UIColor.white.cgColor,
                .paragraphStyle: paragraphStyle
            ]
            let attrStr = NSAttributedString(string: cue.displayText, attributes: attrs)
            let framesetter = CTFramesetterCreateWithAttributedString(attrStr)
            let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter,
                CFRange(location: 0, length: attrStr.length),
                nil,
                CGSize(width: textWidth, height: 3200),
                nil
            )

            let textHeight = ceil(suggested.height)
            let rowHeight = ceil(textHeight + verticalPad * 2)
            let imgW = Int(ceil(canvasWidth + blurPad * 2))
            let imgH = Int(ceil(rowHeight + blurPad * 2))

            guard let ctx = CGContext(
                data: nil,
                width: imgW,
                height: imgH,
                bitsPerComponent: 8,
                bytesPerRow: imgW * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                cursorY += rowHeight
                continue
            }

            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setAllowsFontSmoothing(true)
            ctx.setShouldSmoothFonts(true)
            ctx.setAllowsFontSubpixelPositioning(true)
            ctx.setShouldSubpixelPositionFonts(true)
            ctx.clear(CGRect(x: 0, y: 0, width: imgW, height: imgH))

            let textRect = CGRect(
                x: blurPad + sideInset,
                y: blurPad + verticalPad,
                width: textWidth,
                height: textHeight + 6
            )
            let path = CGPath(rect: textRect, transform: nil)
            let ctFrame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attrStr.length), path, nil)
            CTFrameDraw(ctFrame, ctx)

            guard let sharp = ctx.makeImage() else {
                cursorY += rowHeight
                continue
            }

            let ciInput = CIImage(cgImage: sharp)
            let blurred: CGImage
            if let filter = CIFilter(name: "CIGaussianBlur") {
                filter.setValue(ciInput, forKey: kCIInputImageKey)
                filter.setValue(4.8, forKey: kCIInputRadiusKey)
                let crop = CGRect(x: 0, y: 0, width: imgW, height: imgH)
                if let out = filter.outputImage?.cropped(to: crop),
                   let cgBlurred = ciContext.createCGImage(out, from: crop) {
                    blurred = cgBlurred
                } else {
                    blurred = sharp
                }
            } else {
                blurred = sharp
            }

            result.append(RenderedCue(
                cueIndex: idx,
                cue: cue,
                rowTop: cursorY,
                rowHeight: rowHeight,
                sharpImage: sharp,
                blurredImage: blurred,
                imagePadding: blurPad
            ))
            cursorY += rowHeight
        }

        return result
    }

    // MARK: - Audio + Video Muxing

    private static func muxVideo(
        _ videoURL: URL,
        withAudio audioURL: URL,
        startSec: Double,
        endSec: Double,
        to outputURL: URL
    ) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)

        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        guard let srcVideo = videoTracks.first else {
            throw ClipExportError.exportFailed("缺少视频轨道")
        }
        let videoDuration = try await videoAsset.load(.duration)

        guard let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ClipExportError.writerSetupFailed
        }
        try compVideo.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration), of: srcVideo, at: .zero)

        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        guard let srcAudio = audioTracks.first else {
            throw ClipExportError.missingAudioTrack
        }
        let fullAudioDuration = try await audioAsset.load(.duration)
        let fullAudioSec = fullAudioDuration.seconds
        let safeStart = min(max(0, startSec), max(0, fullAudioSec - 0.1))
        let safeDur = min(videoDuration.seconds, max(0.1, min(endSec, fullAudioSec) - safeStart))

        guard let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ClipExportError.writerSetupFailed
        }
        let audioRange = CMTimeRange(
            start: CMTime(seconds: safeStart, preferredTimescale: 24_000),
            duration: CMTime(seconds: safeDur, preferredTimescale: 24_000)
        )
        try compAudio.insertTimeRange(audioRange, of: srcAudio, at: .zero)

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        // Fast lossless passthrough for H.264 + AAC (.m4a), with automatic fallback for non-AAC sources.
        do {
            try await runExportSession(composition: composition, preset: AVAssetExportPresetPassthrough, to: outputURL)
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            try await runExportSession(composition: composition, preset: AVAssetExportPresetHighestQuality, to: outputURL)
        }
    }

    private static func runExportSession(composition: AVMutableComposition, preset: String, to outputURL: URL) async throws {
        guard let session = AVAssetExportSession(asset: composition, presetName: preset) else {
            throw ClipExportError.exportFailed("无法创建导出会话")
        }
        session.shouldOptimizeForNetworkUse = true
        try await session.export(to: outputURL, as: .mp4)
    }
}
