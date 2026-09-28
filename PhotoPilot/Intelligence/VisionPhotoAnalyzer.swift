import Foundation
import CoreGraphics
import ImageIO
import Vision

/// Output of the deterministic stage for one photo.
nonisolated struct VisionAnalysisResult: Sendable {
    var stage: VisionStage
    var featurePrint: [Float]?
}

/// The seam between the coordinator and Vision, so tests can use a fake.
protocol PhotoAnalyzing: Sendable {
    func analyze(photoAt url: URL) async throws -> VisionAnalysisResult
}

nonisolated enum VisionAnalysisError: Error, Sendable {
    case unreadableImage
}

/// One decode per photo (1024 px long edge via ImageIO), then Vision requests on that image
/// and PhotoPilot's own sharpness / exposure measurements on a 512 px luminance plane.
/// Runs on the concurrent pool; the caller bounds how many run at once.
nonisolated struct VisionPhotoAnalyzer: PhotoAnalyzing, Sendable {
    static let decodePixelSize = 1024
    static let signalPixelSize = 512
    /// Faces shorter than this fraction of the image height are too small for the eye heuristic.
    static let minimumFaceHeightForEyes = 0.06

    @concurrent
    func analyze(photoAt url: URL) async throws -> VisionAnalysisResult {
        guard let image = Self.decode(url: url, maxPixelSize: Self.decodePixelSize) else { throw VisionAnalysisError.unreadableImage }
        let handler = ImageRequestHandler(image)

        var featurePrintRequest = GenerateImageFeaturePrintRequest()
        var faceRequest = DetectFaceRectanglesRequest()
        var humanRequest = DetectHumanRectanglesRequest()
        humanRequest.upperBodyOnly = false
        var poseRequest = DetectHumanBodyPoseRequest()
        var classifyRequest = ClassifyImageRequest()
        var aestheticsRequest = CalculateImageAestheticsScoresRequest()
        Self.pinToCPUIfNeeded(&featurePrintRequest)
        Self.pinToCPUIfNeeded(&faceRequest)
        Self.pinToCPUIfNeeded(&humanRequest)
        Self.pinToCPUIfNeeded(&poseRequest)
        Self.pinToCPUIfNeeded(&classifyRequest)
        Self.pinToCPUIfNeeded(&aestheticsRequest)

        // Each request may fail independently (e.g. a model asset missing); a failure only
        // blanks its own signals.
        let featurePrint = try? await handler.perform(featurePrintRequest)
        var faces = (try? await handler.perform(faceRequest)) ?? []
        var qualityFaces: [FaceObservation] = []
        if !faces.isEmpty {
            var landmarks = DetectFaceLandmarksRequest()
            landmarks.inputFaceObservations = faces
            Self.pinToCPUIfNeeded(&landmarks)
            var quality = DetectFaceCaptureQualityRequest()
            quality.inputFaceObservations = faces
            Self.pinToCPUIfNeeded(&quality)
            if let withLandmarks = try? await handler.perform(landmarks) { faces = withLandmarks }
            qualityFaces = (try? await handler.perform(quality)) ?? []
        }
        let humans = (try? await handler.perform(humanRequest)) ?? []
        let poses = (try? await handler.perform(poseRequest)) ?? []
        let classifications = (try? await handler.perform(classifyRequest)) ?? []
        let aesthetics = try? await handler.perform(aestheticsRequest)

        guard let plane = LuminancePlane(image: image, maxPixelSize: Self.signalPixelSize) else { throw VisionAnalysisError.unreadableImage }
        let fileSize = PhotoFileStore.imageSize(at: url)
        let stage = Self.makeStage(
            plane: plane, pixelWidth: fileSize?.width ?? image.width, pixelHeight: fileSize?.height ?? image.height,
            faces: faces, qualityFaces: qualityFaces, humans: humans, poses: poses, classifications: classifications, aesthetics: aesthetics,
            hasFeaturePrint: featurePrint != nil
        )
        return VisionAnalysisResult(stage: stage, featurePrint: featurePrint.map(Self.floats))
    }

    // MARK: Assembly (pure; Vision types in, VisionStage out)

    static func makeStage(plane: LuminancePlane, pixelWidth: Int, pixelHeight: Int,
                          faces: [FaceObservation], qualityFaces: [FaceObservation] = [], humans: [HumanObservation], poses: [HumanBodyPoseObservation],
                          classifications: [ClassificationObservation], aesthetics: ImageAestheticsScoresObservation?,
                          hasFeaturePrint: Bool) -> VisionStage {
        let faceSignals: [FaceSignal] = faces.map { face in
            let box = NormalizedBox(face.boundingBox.cgRect)
            var eyesOpen: Bool?
            if box.height >= minimumFaceHeightForEyes, let landmarks = face.landmarks {
                let ratios = [landmarks.leftEye, landmarks.rightEye].compactMap { region in
                    ImageSignals.eyeAspectRatio(region.points.map { CGPoint(x: $0.x, y: $0.y) })
                }
                if ratios.count == 2 { eyesOpen = ratios.max()! >= ImageSignals.eyesOpenThreshold }
            }
            let quality = face.captureQuality ?? qualityFaces.first {
                abs($0.boundingBox.cgRect.midX - face.boundingBox.cgRect.midX) < 0.01 && abs($0.boundingBox.cgRect.midY - face.boundingBox.cgRect.midY) < 0.01
            }?.captureQuality
            return FaceSignal(
                box: box,
                captureQuality: quality.map { Double($0.score) },
                yawDegrees: face.yaw.converted(to: .degrees).value,
                rollDegrees: face.roll.converted(to: .degrees).value,
                eyesOpen: eyesOpen
            )
        }

        let personBoxes = humans.map { NormalizedBox($0.boundingBox.cgRect) }
        let primary = personBoxes.max { $0.area < $1.area } ?? faceSignals.map(\.box).max { $0.area < $1.area }

        var fullBody: Bool?
        if !personBoxes.isEmpty {
            let anklesFound = poses.contains { pose in
                let joints = pose.allJoints()
                let left = joints[.leftAnkle], right = joints[.rightAnkle]
                return (left?.confidence ?? 0) >= 0.3 && (right?.confidence ?? 0) >= 0.3
            }
            let boxInsideBottom = primary.map { $0.minY > 0.02 } ?? false
            fullBody = anklesFound || (boxInsideBottom && (primary?.height ?? 0) > 0.45)
        }

        var clipping: EdgeClipping = []
        if let primary {
            if primary.maxY >= 0.985 { clipping.insert(.top) }
            if primary.minY <= 0.015 { clipping.insert(.bottom) }
            if primary.minX <= 0.015 { clipping.insert(.left) }
            if primary.maxX >= 0.985 { clipping.insert(.right) }
        }

        let framing: FramingCategory
        if primary == nil { framing = .noPerson }
        else if fullBody == true { framing = (primary!.height < 0.35) ? .wide : .fullBody }
        else if let face = faceSignals.map(\.box).max(by: { $0.area < $1.area }), face.height >= 0.22 { framing = .closeUp }
        else { framing = .halfBody }

        let signalPlane = primary.map { plane.cropped(to: $0) } ?? plane
        let variance = ImageSignals.laplacianVariance(signalPlane)
        let exposure = ImageSignals.exposure(signalPlane)

        let tags = classifications
            .filter { $0.confidence >= 0.3 }
            .sorted { $0.confidence > $1.confidence }
            .prefix(8)
            .map(\.identifier)

        return VisionStage(
            analyzedAt: .now, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            sharpness: ImageSignals.normalizedSharpness(variance: variance),
            likelyBlurred: variance < ImageSignals.blurVarianceFloor,
            meanLuminance: exposure.meanLuminance,
            clippedHighlightFraction: exposure.clippedHighlightFraction,
            crushedShadowFraction: exposure.crushedShadowFraction,
            exposureQuality: exposure.quality,
            faces: faceSignals, personCount: personBoxes.count, personBoxes: personBoxes,
            primarySubject: primary, fullBodyLikelyVisible: fullBody, framing: framing, edgeClipping: clipping,
            headroom: primary.map { 1 - $0.maxY },
            sceneTags: Array(tags),
            aestheticsScore: aesthetics.map { Double($0.overallScore) },
            isUtilityImage: aesthetics?.isUtility,
            hasFeaturePrint: hasFeaturePrint
        )
    }

    // MARK: Helpers

    static func floats(_ observation: FeaturePrintObservation) -> [Float] {
        let count = observation.elementCount
        return observation.data.withUnsafeBytes { buffer in
            (0..<count).map { buffer.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Float>.size, as: Float.self) }
        }
    }

    static func decode(url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The simulator cannot create a GPU/ANE inference context; pin every stage to the CPU there.
    static func pinToCPUIfNeeded<R: VisionRequest>(_ request: inout R) {
        #if targetEnvironment(simulator)
        for (stage, devices) in request.supportedComputeStageDevices {
            if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                request.setComputeDevice(cpu, for: stage)
            }
        }
        #endif
    }
}
