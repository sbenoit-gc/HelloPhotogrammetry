/*
See the LICENSE.txt file for this sample’s licensing information.

Abstract:
RealityKit Object Creation command line tools.
*/

import ArgumentParser  // Available from Apple: https://github.com/apple/swift-argument-parser
import Foundation
import os
import RealityKit
import Metal
import ImageIO
import simd
import UniformTypeIdentifiers
import Vision
import CoreImage


private let logger = Logger(subsystem: "com.apple.sample.photogrammetry",
                            category: "HelloPhotogrammetry")

/// Implements the main command structure, defines the command-line arguments,
/// and specifies the main run loop.
struct HelloPhotogrammetry: ParsableCommand {
    
    private typealias Configuration = PhotogrammetrySession.Configuration
    private typealias Request = PhotogrammetrySession.Request
    
    public static let configuration = CommandConfiguration(
        abstract: "Reconstructs 3D USDZ model from a folder of images.",
        version: "2.5.2"
        )
    
    @Argument(help: "The local input file folder of images.")
    private var inputFolder: String
    
    @Argument(help: "Full path to the USDZ output file (optional when --posses-only is used).")
    private var outputFilename: String?
    
    @Option(name: .shortAndLong,
            parsing: .next,
            help: "detail {preview, reduced, medium, full, raw}  Detail of output model in terms of mesh size and texture size.",
            transform: Request.Detail.init)
    private var detail: Request.Detail? = nil
    
    @Option(name: [.customShort("o"), .long],
            parsing: .next,
            help: "sampleOrdering {unordered, sequential}  Setting to sequential may speed up computation if images are captured in a spatially sequential pattern.",
            transform: Configuration.SampleOrdering.init)
    private var sampleOrdering: Configuration.SampleOrdering?
    
    @Option(name: .shortAndLong,
            parsing: .next,
            help: "featureSensitivity {normal, high}  Set to high if the scanned object does not contain a lot of discernible structures, edges or textures.",
            transform: Configuration.FeatureSensitivity.init)
    private var featureSensitivity: Configuration.FeatureSensitivity?
   
    @Flag(name: .long, 
	help: "Disable automatic foreground object masking (useful for full scenes and room scans).")
    private var disableObjectMasking: Bool = false

    @Flag(name: .long, 
	help: "Quad-based mesh insted of triangles (macOS 14+)")
    private var quads: Bool = false 

@Option(name: .long,
        parsing: .next,
        help: "Max polygons for custom detail mode,auto-selects custom detail mode (e.g. 500000).")
private var maxPolygons: UInt?

@Option(name: .long,
        parsing: .next,
        help: "Max texture size in custom detail mode {1k, 2k, 4k, 8k, 16k}.")
private var textureSize: String?

@Option(name: .long,
        parsing: .next,
        help: "Texture mage format for custom detail mode {png, jpeg}.")
private var textureFormat: String?
    
@Option(name: .long,
    parsing: .next,
        help: "Folder to export COLMAP sparse files to")
private var colmapDir: String?
    
@Option(name: .long,
    parsing: .next,
    help: "Image format for colmap images, defuals jpg, optional png")
    private var imageFormat: String?

@Flag(name: .long,
    help: "Export the foreground masks in the colmap masks folder")
    private var exportMasks: Bool = false

@Flag(name: .long,
          help: "Export only camera poses and sparse point cloud (requires --colmap-dir).")
    private var posesOnly: Bool = false

@Option(name: .long,
        parsing: .next,
        help: "Folder to dump temp files in, overrides TMPDIR env var")
    private var tempDir: String?
    
@Option(name: .long,
        parsing: .next,
        help: "Folder for intermediatery cache reconstruction data ")
private var checkpointDir: String?
    
@Option(name: .long,
            parsing: .next,
            help: "Path to cfg file of key=value defaults, ofet ~/.Hellophotogrammetry.cfg")
    private var config: String?
    
    @Option(name: .long,
            parsing: .next,
            help: "Author name for model meta data")
    private var author: String?
    
    @Option(name: .long,
            parsing: .next,
            help: "Copyright for model meta data")
    private var copyright: String?
    
mutating func validate() throws {
    if posesOnly && colmapDir == nil {
        throw ValidationError("--poses-only requires --colmap-dir <path>.")
    }
    if !posesOnly && outputFilename == nil {
        throw ValidationError("Missing expected argument '<output-filename>' (or pass --poses-only).")
    }

    if let imgFmt = imageFormat?.lowercased(), !["jpg", "jpeg", "png"].contains(imgFmt) {
        throw ValidationError("Invalid --image-format '\(imgFmt)'. Must be 'jpg' or 'png'.")
    }
    
    if exportMasks && colmapDir == nil {
        throw ValidationError("--export-masks requires --colmap-dir to be specified.")
    }

    let hasCustomFlag = (maxPolygons != nil || textureSize != nil || textureFormat != nil)
    if hasCustomFlag, let detail = detail {
        if #available(macOS 15.0, *) {
            if detail != .custom {
                throw ValidationError("Cannot combine -d \(detail) with --max-polygons, --texture-size, or --texture-format.")
            }
        }
    }
}


 
    /// The main run loop entered at the end of the file.
    func run() {
        guard PhotogrammetrySession.isSupported else {
            logger.error("Program terminated early because the hardware doesn't support Object Capture.")
            print("Object Capture is not available on this computer.")
            Foundation.exit(1)
        }
        
        let inputFolderUrl = URL(fileURLWithPath: inputFolder, isDirectory: true)
        
        if let tempDir = tempDir {
            let tempUrl = URL(fileURLWithPath: tempDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: tempUrl, withIntermediateDirectories: true)
                setenv("TMPDIR", tempUrl.path, 1)
                logger.log("Using custom TMPDIR: \(tempUrl.path)")
            if getenv("HP_TMPDIR_APPLIED") == nil {
                setenv("TMPDIR", tempUrl.path, 1)
                setenv("HP_TMPDIR_APPLIED", "1", 1)
                execv(CommandLine.arguments[0], CommandLine.unsafeArgv)
            }

        }
        
        let configuration = makeConfigurationFromArguments()
        logger.log("Using configuration: \(String(describing: configuration))")
        
        // Try to create the session, or else exit.
        var maybeSession: PhotogrammetrySession? = nil
        do {
            maybeSession = try PhotogrammetrySession(input: inputFolderUrl,
                                                     configuration: configuration)
            logger.log("Successfully created session.")
        } catch {
            logger.error("Error creating session: \(String(describing: error))")
            Foundation.exit(1)
        }
        guard let session = maybeSession else {
            Foundation.exit(1)
        }
        
        let exportColmapDir = colmapDir
        
        let targetOutputFilename = outputFilename
        let isPosesOnly = posesOnly
        let metaAuthor = author
        let metaCopyright = copyright
        
        let runStartTime = Date()
        let inputFolderPath = inputFolder
        
        let colmapImageFormat = imageFormat
        let shouldExportMasks = exportMasks
    
        
        let waiter = Task {
            var capturedPoses: Any? = nil
            var capturedPointCloud: Any? = nil
            var skippedSampleCount = 0
            var invalidSampleCount = 0
            var alignedImageCount: Int? = nil
            var sparsePointCount: Int? = nil
            
            do {
                for try await output in session.outputs {
                    switch output {
                        case .invalidSample(let id, let reason):
                            invalidSampleCount += 1
                            logger.warning("Invalid Sample! id=\(id) reason=\"\(reason)\"")
                        case .skippedSample(let id):
                            skippedSampleCount += 1
                            logger.warning("Sample id=\(id) was skipped by processing.")

                        case .processingComplete:
                        if #available(macOS 15.0, *), let dirPath = exportColmapDir {
                                do {
                                    try ColmapExporter.export(poses: capturedPoses as? PhotogrammetrySession.Poses,
                                                              pointCloud: capturedPointCloud as? PhotogrammetrySession.PointCloud,
                                                              toDirectoryPath: dirPath,
                                                              imageFormat: colmapImageFormat,
                                                              exportMasks: shouldExportMasks)
                                    print("COLMAP sparse files written to: \(dirPath)")
                                } catch {
                                    fputs("Error exporting COLMAP files: \(error)\n", stderr)
                                    Foundation.exit(1)
                                }
                            }
                            logger.log("Processing is complete!")
                        if !isPosesOnly, let outPath = targetOutputFilename {
                            do {
                                try MetadataEmbedder.embed(outputPath: outPath,
                                                           author: metaAuthor,
                                                           copyright: metaCopyright)
                            } catch {
                                fputs("Warning: Failed to embed metadata: \(error.localizedDescription)\n", stderr)
                            }
                        }
                        let elapsed = Date().timeIntervalSince(runStartTime)
                        let validExts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff"]
                        let totalInputs = ((try? FileManager.default.contentsOfDirectory(atPath: inputFolderPath)) ?? [])
                            .filter { !$0.hasPrefix(".") && validExts.contains(($0 as NSString).pathExtension.lowercased()) }
                            .count
                        var parts = ["Summary: \(totalInputs) input images"]
                        if #available(macOS 15.0, *) {
                            if let poses = capturedPoses as? PhotogrammetrySession.Poses {
                                parts.append("\(poses.posesBySample.count) aligned")
                            }
                            if let cloud = capturedPointCloud as? PhotogrammetrySession.PointCloud {
                                parts.append("\(cloud.points.count) sparse points")
                            }
                        }

                        
                        if skippedSampleCount > 0 || invalidSampleCount > 0 {
                            parts.append("\(skippedSampleCount) skipped, \(invalidSampleCount) invalid")
                        }
                        if let pts = sparsePointCount {
                            parts.append("\(pts) sparse points")
                        }
                        if !isPosesOnly, let outPath = targetOutputFilename {
                            parts.append("output=\(outPath)")
                        }
                        if let colmap = exportColmapDir {
                            parts.append("colmap=\(colmap)")
                        }
                        parts.append(String(format: "time=%.2fs", elapsed))
                        print(parts.joined(separator: " | "))

                        Foundation.exit(0)
                        case .requestError(let request, let error):
                            logger.error("Request \(String(describing: request)) had an error: \(String(describing: error))")
                        case .requestComplete(let request, let result):
                            switch result {
                            case .modelFile(let url):
                                logger.log("\tmodelFile available at url=\(url)")
                            case .poses(let poses):
                                logger.log("\tposes received (\(poses.posesBySample.count) samples)")
                                capturedPoses = poses
                                alignedImageCount = poses.posesBySample.count
                            case .pointCloud(let pointCloud):
                            logger.log("\tpointCloud received (\(pointCloud.points.count) points)")
                            capturedPointCloud = pointCloud
                                
                        default:
                            logger.warning("\tUnexpected result for \(String(describing: request))")
                        }

                        case .requestProgress(let request, let fractionComplete):
                            HelloPhotogrammetry.handleRequestProgress(request: request,
                                                                      fractionComplete: fractionComplete)
                        case .inputComplete:  // data ingestion only!
                            logger.log("Data ingestion is complete.  Beginning processing...")
                        
                        case .automaticDownsampling:
                            logger.warning("Automatic downsampling was applied!")
                        case .processingCancelled:
                            logger.warning("Processing was cancelled.")
                        case .requestProgressInfo(_, let progressInfo):
                            logger.log("Progress Request Received. Time remaining: \(progressInfo.estimatedRemainingTime.debugDescription)")
                        case .stitchingIncomplete:
                            logger.warning("Received stitching incomplete message.")
                        @unknown default:
                            logger.error("Output: unhandled message: \(output.localizedDescription)")

                    }
                }
            } catch {
                logger.error("Output: ERROR = \(String(describing: error))")
                Foundation.exit(0)
            }
        }
        
        // The compiler may deinitialize these objects since they may appear to be
        // unused. This keeps them from being deallocated until they exit.
        withExtendedLifetime((session, waiter)) {
            // Run the main process call on the request, then enter the main run
            // loop until you get the published completion event or error.
            do {
                let requests = makeRequestsFromArguments()
                logger.log("Using requests: \(String(describing: requests))")
                try session.process(requests: requests )
                // Enter the infinite loop dispatcher used to process asynchronous
                // blocks on the main queue. You explicitly exit above to stop the loop.
                RunLoop.main.run()
            } catch {
                logger.critical("Process got error: \(String(describing: error))")
                Foundation.exit(1)
            }
        }
    }

    /// Creates the session configuration by overriding any defaults with arguments specified.
    private func makeConfigurationFromArguments() -> PhotogrammetrySession.Configuration {
        var configuration = PhotogrammetrySession.Configuration()
        sampleOrdering.map { configuration.sampleOrdering = $0 }
        featureSensitivity.map { configuration.featureSensitivity = $0 }
	configuration.isObjectMaskingEnabled = !disableObjectMasking
if #available(macOS 15.0, *) {
    
    if let checkpointDir = checkpointDir {
        let cpUrl = URL(fileURLWithPath: checkpointDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: cpUrl, withIntermediateDirectories: true)
        configuration.checkpointDirectory = cpUrl
    }
    
    if quads {
        configuration.meshPrimitive = .quad
    }
    if maxPolygons != nil || textureSize != nil || textureFormat != nil || detail == .custom {
        var spec = PhotogrammetrySession.Configuration.CustomDetailSpecification()
        if let maxPolygons = maxPolygons {
            spec.maximumPolygonCount = maxPolygons
        }
        if let size = textureSize?.lowercased() {
            switch size {
            case "1k", "1024": spec.maximumTextureDimension = .oneK
            case "2k", "2048": spec.maximumTextureDimension = .twoK
            case "4k", "4096": spec.maximumTextureDimension = .fourK
            case "8k", "8192": spec.maximumTextureDimension = .eightK
            case "16k", "16384": spec.maximumTextureDimension = .sixteenK
            default:
                fputs("Warning: Unknown texture size '\(size)', using default.\n", stderr)
            }
        }
        if let fmt = textureFormat?.lowercased() {
            switch fmt {
            case "png": spec.textureFormat = .png
            case "jpg", "jpeg": spec.textureFormat = .jpeg(compressionQuality: 0.9)
            default:
                fputs("Warning: Unknown texture format '\(fmt)', using default.\n", stderr)
            }
        }
        configuration.customDetailSpecification = spec
    }
}

        return configuration
    }

    /// Creates a request to use based on the command-line arguments.
    private func makeRequestsFromArguments() -> [PhotogrammetrySession.Request] {
        var requests: [PhotogrammetrySession.Request] = []
        
        if !posesOnly, let outPath = outputFilename {
            let outputUrl = URL(fileURLWithPath: outPath)
            if #available(macOS 15.0, *), (maxPolygons != nil || textureSize != nil || textureFormat != nil) {
                requests.append(.modelFile(url: outputUrl, detail: .custom))
            } else if let detailSetting = detail {
                requests.append(.modelFile(url: outputUrl, detail: detailSetting))
            } else {
                requests.append(.modelFile(url: outputUrl))
            }
        }
        
        if #available(macOS 15.0, *), colmapDir != nil {
            requests.append(.poses)
            requests.append(.pointCloud)
        }
        
        return requests
    }

 
    /// Called when the the session sends a request completed message.
    private static func handleRequestComplete(request: PhotogrammetrySession.Request,
                                              result: PhotogrammetrySession.Result) {
        logger.log("Request complete: \(String(describing: request)) with result...")
        switch result {
            case .modelFile(let url):
                logger.log("\tmodelFile available at url=\(url)")
            default:
                logger.warning("\tUnexpected result: \(String(describing: result))")
        }
    }
    
    /// Called when the sessions sends a progress update message.
    private static func handleRequestProgress(request: PhotogrammetrySession.Request,
                                              fractionComplete: Double) {
        logger.log("Progress(request = \(String(describing: request)) = \(fractionComplete)")
    }

}

// MARK: - Helper Functions / Extensions

private func handleRequestProgress(request: PhotogrammetrySession.Request,
                                   fractionComplete: Double) {
    print("Progress(request = \(String(describing: request)) = \(fractionComplete)")
}

/// Error thrown when an illegal option is specified.
private enum IllegalOption: Swift.Error {
    case invalidDetail(String)
    case invalidSampleOverlap(String)
    case invalidSampleOrdering(String)
    case invalidFeatureSensitivity(String)
}

/// Extension to add a throwing initializer used as an option transform to verify the user-supplied arguments.
@available(macOS 12.0, *)
extension PhotogrammetrySession.Request.Detail {
    init(_ detail: String) throws {
        switch detail {
            case "preview": self = .preview
            case "reduced": self = .reduced
            case "medium": self = .medium
            case "full": self = .full
            case "raw": self = .raw
	    case "custom":
	        if #available(macOS 15.0, *) {
	            self = .custom
	        } else {
	            throw IllegalOption.invalidDetail(detail)
	        }
             default: throw IllegalOption.invalidDetail(detail)
         }
    }
} 	

@available(macOS 12.0, *)
extension PhotogrammetrySession.Configuration.SampleOrdering {
    init(sampleOrdering: String) throws {
        if sampleOrdering == "unordered" {
            self = .unordered
        } else if sampleOrdering == "sequential" {
            self = .sequential
        } else {
            throw IllegalOption.invalidSampleOrdering(sampleOrdering)
        }
    }
    
}

@available(macOS 12.0, *)
extension PhotogrammetrySession.Configuration.FeatureSensitivity {
    init(featureSensitivity: String) throws {
        if featureSensitivity == "normal" {
            self = .normal
        } else if featureSensitivity == "high" {
            self = .high
        } else {
            throw IllegalOption.invalidFeatureSensitivity(featureSensitivity)
        }
    }
}


// MARK: - User Config File Loader

private enum ConfigLoader {
    
    static func mergedArguments() -> [String] {
        let cliArgs = Array(CommandLine.arguments.dropFirst())
        
        // Skip config injection when user only asks for --help / -h
        if cliArgs.contains("-h") || cliArgs.contains("--help") || cliArgs.contains("--version") {
            return cliArgs
        }
        
        let configUrl = resolveConfigURL(from: cliArgs)
        guard FileManager.default.fileExists(atPath: configUrl.path),
              let contents = try? String(contentsOf: configUrl, encoding: .utf8) else {
            return cliArgs
        }
        
        let configArgs = parseConfig(contents)
        
        // Separate positional arguments from CLI flags so config flags insert
        // cleanly before explicit CLI flags (allowing CLI flags to override config)
        return configArgs + cliArgs
    }
    
    private static func resolveConfigURL(from cliArgs: [String]) -> URL {
        if let idx = cliArgs.firstIndex(of: "--config"), idx + 1 < cliArgs.count {
            let expanded = (cliArgs[idx + 1] as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded)
        }
        if let eqArg = cliArgs.first(where: { $0.hasPrefix("--config=") }) {
            let raw = String(eqArg.dropFirst("--config=".count))
            let expanded = (raw as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded)
        }
        let defaultPath = ("~/.HelloPhotogrammetry.cfg" as NSString).expandingTildeInPath
        return URL(fileURLWithPath: defaultPath)
    }
    
    private static func parseConfig(_ contents: String) -> [String] {
        var args: [String] = []
        let boolFlags: Set<String> = [
            "disable-object-masking",
            "quads",
            "poses-only"
        ]
        
        for rawLine in contents.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") {
                continue
            }
            guard let eqIdx = trimmed.firstIndex(of: "=") else { continue }
            
            let key = trimmed[..<eqIdx]
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            var val = trimmed[trimmed.index(after: eqIdx)...]
                .trimmingCharacters(in: .whitespaces)
            
            // Strip optional surrounding quotes
            if (val.hasPrefix("\"") && val.hasSuffix("\"")) ||
               (val.hasPrefix("'") && val.hasSuffix("'")), val.count >= 2 {
                val = String(val.dropFirst().dropLast())
            }
            if val.isEmpty { continue }
            
            if boolFlags.contains(key) {
                switch val.lowercased() {
                case "true", "yes", "1", "on":
                    args.append("--\(key)")
                default:
                    break
                }
            } else {
                let expandedVal = (val as NSString).expandingTildeInPath
                args.append("--\(key)")
                args.append(expandedVal)
            }
        }
        return args
    }
}


// MARK: - COLMAP Sparse Exporter

@available(macOS 15.0, *)
private enum ColmapExporter {
    
    private struct CameraKey: Hashable {
        let width: Int
        let height: Int
        let fx: Double
        let fy: Double
        let cx: Double
        let cy: Double
    }
    
    static func export(poses: PhotogrammetrySession.Poses?,
                       pointCloud: PhotogrammetrySession.PointCloud?,
                       toDirectoryPath dirPath: String,
                       imageFormat: String? = nil,
                       exportMasks: Bool = false ) throws {
        guard let poses = poses else { return }
        let fm = FileManager.default
        let outDir = URL(fileURLWithPath: dirPath, isDirectory: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
       
        // Resolve sibling images/ folder (e.g. <dataset>/sparse/0 -> <dataset>/images)
        let datasetRoot: URL
        if outDir.lastPathComponent == "0" && outDir.deletingLastPathComponent().lastPathComponent == "sparse" {
            datasetRoot = outDir.deletingLastPathComponent().deletingLastPathComponent()
        } else {
            datasetRoot = outDir.deletingLastPathComponent()
        }
        let imagesOutDir = datasetRoot.appendingPathComponent("images", isDirectory: true)
        try fm.createDirectory(at: imagesOutDir, withIntermediateDirectories: true)
        
        let masksOutDir = datasetRoot.appendingPathComponent("masks", isDirectory: true)
        if exportMasks {
            try fm.createDirectory(at: masksOutDir, withIntermediateDirectories: true)
        }

        

        let usePNG = (imageFormat?.lowercased() == "png")
        let targetExt = usePNG ? "png" : "jpg"
        // Convert RealityKit (Y-up, -Z forward) c2w -> COLMAP (Y-down, +Z forward) c2w
        let rkToColmapAxes = simd_float4x4(diagonal: SIMD4<Float>(1, -1, -1, 1))
        
        var cameraIdByKey: [CameraKey: Int] = [:]
        var orderedCameras: [(id: Int, key: CameraKey)] = []
        var imageLines: [String] = []
        var nextImageID = 1
        
        for sampleID in poses.posesBySample.keys.sorted() {
            guard let pose = poses.posesBySample[sampleID] else { continue }
            
            let imageUrl = poses.urlsBySample[sampleID]
            let baseName: String
            if let srcUrl = imageUrl {
                baseName = srcUrl.deletingPathExtension().lastPathComponent
            } else {
                baseName = String(format: "frame_%05d", sampleID)
            }
            let exportedFileName = "\(baseName).\(targetExt)"
            let exportedImageUrl = imagesOutDir.appendingPathComponent(exportedFileName)

            if let srcUrl = imageUrl {
                try writeBundledImage(from: srcUrl, to: exportedImageUrl, asPNG: usePNG)
                if exportMasks {
                    let exportedMaskUrl = masksOutDir.appendingPathComponent(exportedFileName)
                    try writeForegroundMask(from: srcUrl, to: exportedMaskUrl, asPNG: usePNG)
                }
            }

            
            
            let info = imageUrl.flatMap { readImageInfo(url: $0) }
            let w = Double(info?.width ?? 1920)
            let h = Double(info?.height ?? 1080)
            let fx: Double
            if let f35 = info?.focalLength35mm, f35 > 0 {
                fx = max(w, h) * (f35 / 36.0)
            } else {
                fx = max(w, h)
            }
            let fy = fx
            let cx = w * 0.5
            let cy = h * 0.5

            let camKey = CameraKey(width: Int(w), height: Int(h), fx: fx, fy: fy, cx: cx, cy: cy)
            
            let cameraID: Int
            if let existingID = cameraIdByKey[camKey] {
                cameraID = existingID
            } else {
                cameraID = orderedCameras.count + 1
                cameraIdByKey[camKey] = cameraID
                orderedCameras.append((id: cameraID, key: camKey))
            }
            
            let orientation = info?.orientation ?? 1
            let exifRot: simd_float4x4
            switch orientation {
            case 6: // 90° CW to upright portrait
                exifRot = simd_float4x4(
                    SIMD4<Float>( 0, -1, 0, 0),
                    SIMD4<Float>( 1,  0, 0, 0),
                    SIMD4<Float>( 0,  0, 1, 0),
                    SIMD4<Float>( 0,  0, 0, 1)
                )
            case 8: // 90° CCW to upright portrait
                exifRot = simd_float4x4(
                    SIMD4<Float>( 0,  1, 0, 0),
                    SIMD4<Float>(-1,  0, 0, 0),
                    SIMD4<Float>( 0,  0, 1, 0),
                    SIMD4<Float>( 0,  0, 0, 1)
                )
            case 3: // 180° upside-down landscape
                exifRot = simd_float4x4(
                    SIMD4<Float>(-1,  0, 0, 0),
                    SIMD4<Float>( 0, -1, 0, 0),
                    SIMD4<Float>( 0,  0, 1, 0),
                    SIMD4<Float>( 0,  0, 0, 1)
                )
            default: // 1 (upright landscape)
                exifRot = matrix_identity_float4x4
            }

            let c2wColmap = simd_mul(simd_mul(pose.transform.matrix, rkToColmapAxes), exifRot)
            let w2cColmap = simd_inverse(c2wColmap)
            let rot3x3 = simd_float3x3(
                SIMD3<Float>(w2cColmap.columns.0.x, w2cColmap.columns.0.y, w2cColmap.columns.0.z),
                SIMD3<Float>(w2cColmap.columns.1.x, w2cColmap.columns.1.y, w2cColmap.columns.1.z),
                SIMD3<Float>(w2cColmap.columns.2.x, w2cColmap.columns.2.y, w2cColmap.columns.2.z)
            )
            let q = simd_quatf(rot3x3)
            let t = w2cColmap.columns.3

            let line1 = String(format: "%d %.9f %.9f %.9f %.9f %.9f %.9f %.9f %d %@",
                               nextImageID,
                               Double(q.real), Double(q.imag.x), Double(q.imag.y), Double(q.imag.z),
                               Double(t.x), Double(t.y), Double(t.z),
                               cameraID, exportedFileName as NSString)

            imageLines.append(line1)
            imageLines.append("")
            nextImageID += 1
        }
        
        // 1. cameras.txt
        var camerasTxt = "# Camera list with one line of data per camera:\n"
        camerasTxt += "#   CAMERA_ID, MODEL, WIDTH, HEIGHT, PARAMS[]\n"
        camerasTxt += "# Number of cameras: \(orderedCameras.count)\n"
        for cam in orderedCameras {
            camerasTxt += String(format: "%d PINHOLE %d %d %.6f %.6f %.6f %.6f\n",
                                 cam.id, cam.key.width, cam.key.height,
                                 cam.key.fx, cam.key.fy, cam.key.cx, cam.key.cy)
        }
        try camerasTxt.write(to: outDir.appendingPathComponent("cameras.txt"), atomically: true, encoding: .utf8)
        
        // 2. images.txt
        var imagesTxt = "# Image list with two lines of data per image:\n"
        imagesTxt += "#   IMAGE_ID, QW, QX, QY, QZ, TX, TY, TZ, CAMERA_ID, NAME\n"
        imagesTxt += "#   POINTS2D[] as (X, Y, POINT3D_ID)\n"
        imagesTxt += "# Number of images: \(nextImageID - 1), mean observations per image: 0\n"
        imagesTxt += imageLines.joined(separator: "\n") + "\n"
        try imagesTxt.write(to: outDir.appendingPathComponent("images.txt"), atomically: true, encoding: .utf8)
        
        // 3. points3D.txt
        let points = pointCloud?.points ?? []
        var pointsTxt = "# 3D point list with one line of data per point:\n"
        pointsTxt += "#   POINT3D_ID, X, Y, Z, R, G, B, ERROR, TRACK[] as (IMAGE_ID, POINT2D_INDEX)\n"
        pointsTxt += "# Number of points: \(points.count), mean track length: 0\n"
        for (idx, pt) in points.enumerated() {
            let p = pt.position
            let c = pt.color
            pointsTxt += String(format: "%d %.6f %.6f %.6f %d %d %d 0\n",
                                idx + 1, Double(p.x), Double(p.y), Double(p.z),
                                Int(c.x), Int(c.y), Int(c.z))
        }
        try pointsTxt.write(to: outDir.appendingPathComponent("points3D.txt"), atomically: true, encoding: .utf8)
    }
    
    private static func readImageInfo(url: URL) -> (width: Int, height: Int, focalLength35mm: Double?, orientation: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let isRotated = [5, 6, 7, 8].contains(orientation)
        let finalW = isRotated ? h : w
        let finalH = isRotated ? w : h
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let f35 = (exif?[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber)?.doubleValue
        return (finalW, finalH, f35, orientation)
    }


    
    private static func writeBundledImage(from srcUrl: URL, to dstUrl: URL, asPNG: Bool) throws {
        guard let source = CGImageSourceCreateWithURL(srcUrl as CFURL, nil) else {
            throw NSError(domain: "ColmapExporter", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to open image \(srcUrl.lastPathComponent)"])
        }

        // Apply EXIF orientation into actual pixel layout so images/ and masks/ match 1:1
        guard let ciOriented = CIImage(contentsOf: srcUrl, options: [.applyOrientationProperty: true]) else {
            throw NSError(domain: "ColmapExporter", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to decode image \(srcUrl.lastPathComponent)"])
        }
        let context = CIContext(options: nil)
        guard let cgImage = context.createCGImage(ciOriented, from: ciOriented.extent) else {
            throw NSError(domain: "ColmapExporter", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to render image \(srcUrl.lastPathComponent)"])
        }

        let utType = asPNG ? UTType.png.identifier as CFString : UTType.jpeg.identifier as CFString
        guard let destination = CGImageDestinationCreateWithURL(dstUrl as CFURL, utType, 1, nil) else {
            throw NSError(domain: "ColmapExporter", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to create image destination \(dstUrl.lastPathComponent)"])
        }

        var options: [CFString: Any] = [:]
        if var existingProps = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            existingProps[kCGImagePropertyOrientation] = 1
            if var tiff = existingProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                existingProps[kCGImagePropertyTIFFDictionary] = tiff
            }
            options = existingProps
        }
        if !asPNG {
            options[kCGImageDestinationLossyCompressionQuality] = 0.95
        }

        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "ColmapExporter", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to finalize image \(dstUrl.lastPathComponent)"])
        }
    }

    private static func writeForegroundMask(from srcUrl: URL, to dstUrl: URL, asPNG: Bool) throws {
        guard #available(macOS 14.0, *) else {
            throw NSError(domain: "ColmapExporter", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "--export-masks requires macOS 14.0 or newer."])
        }

        let optionalResult: (VNInstanceMaskObservation, VNImageRequestHandler)? = try autoreleasepool {
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(url: srcUrl, options: [:])
            do {
                try handler.perform([request])
                if let obs = request.results?.first {
                    return (obs, handler)
                }
            } catch {
                // Retry on CPU/GPU if Apple Neural Engine is temporarily locked by RealityKit
                Thread.sleep(forTimeInterval: 0.25)
                let fallbackRequest = VNGenerateForegroundInstanceMaskRequest()
                fallbackRequest.usesCPUOnly = true
                let fallbackHandler = VNImageRequestHandler(url: srcUrl, options: [:])
                try fallbackHandler.perform([fallbackRequest])
                if let fallbackObs = fallbackRequest.results?.first {
                    return (fallbackObs, fallbackHandler)
                }
            }
            return nil
        }

        guard let (result, activeHandler) = optionalResult else {
            print("Warning: No foreground subject detected in \(srcUrl.lastPathComponent) — writing empty (all-black) mask.")
            let info = readImageInfo(url: srcUrl)
            let w = info?.width ?? 1920
            let h = info?.height ?? 1080
            let colorSpace = CGColorSpaceCreateDeviceGray()
            guard let ctx = CGContext(
                data: nil,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ), let blackCG = ctx.makeImage() else {
                throw NSError(domain: "ColmapExporter", code: 5, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to create empty mask for \(srcUrl.lastPathComponent)"
                ])
            }
            let utType: CFString = asPNG ? ("public.png" as CFString) : ("public.jpeg" as CFString)
            guard let dest = CGImageDestinationCreateWithURL(dstUrl as CFURL, utType, 1, nil) else {
                throw NSError(domain: "ColmapExporter", code: 6, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to create mask destination for \(dstUrl.path)"
                ])
            }
            CGImageDestinationAddImage(dest, blackCG, nil)
            guard CGImageDestinationFinalize(dest) else {
                throw NSError(domain: "ColmapExporter", code: 7, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to write empty mask for \(dstUrl.path)"
                ])
            }
            return
        }


        let maskPixelBuffer = try result.generateScaledMaskForImage(
            forInstances: result.allInstances,
            from: activeHandler
        )

        let ciImage = CIImage(cvPixelBuffer: maskPixelBuffer)
        let context = CIContext(options: nil)
        guard let cgMask = context.createCGImage(ciImage, from: ciImage.extent) else {
            throw NSError(domain: "ColmapExporter", code: 6,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to render mask image for \(srcUrl.lastPathComponent)"])
        }

        let utType = asPNG ? UTType.png.identifier as CFString : UTType.jpeg.identifier as CFString
        guard let destination = CGImageDestinationCreateWithURL(dstUrl as CFURL, utType, 1, nil) else {
            throw NSError(domain: "ColmapExporter", code: 7,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to create mask destination \(dstUrl.lastPathComponent)"])
        }

        var options: [CFString: Any] = [:]
        if !asPNG {
            options[kCGImageDestinationLossyCompressionQuality] = 0.95
        }
        CGImageDestinationAddImage(destination, cgMask, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "ColmapExporter", code: 8,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to finalize mask \(dstUrl.lastPathComponent)"])
        }
    }


}

// MARK: - Output Metadata Embedder (OBJ / MTL / USDA / USDZ)

private enum MetadataEmbedder {
    static let generatorTag = "HelloPhotogrammetry (Apple RealityKit Object Capture)"

    static func embed(outputPath: String, author: String?, copyright: String?) throws {
        let outUrl = URL(fileURLWithPath: outputPath)
        let fm = FileManager.default

        if outUrl.pathExtension.lowercased() == "usdz" {
            try embedInUSDZ(usdzUrl: outUrl, author: author, copyright: copyright)
            return
        }

        // Unpacked folder export (.obj, .mtl, .usda, + textures)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: outUrl.path, isDirectory: &isDir), isDir.boolValue else { return }

        let files = try fm.contentsOfDirectory(at: outUrl, includingPropertiesForKeys: nil)
        for fileUrl in files {
            switch fileUrl.pathExtension.lowercased() {
            case "obj", "mtl":
                try prependHashComments(to: fileUrl, author: author, copyright: copyright)
            case "usda":
                try injectUSDAStageMetadata(to: fileUrl, author: author, copyright: copyright)
            default:
                break
            }
        }
    }

    private static func prependHashComments(to fileUrl: URL, author: String?, copyright: String?) throws {
        let original = try String(contentsOf: fileUrl, encoding: .utf8)
        var headerLines = ["# Generator: \(generatorTag)"]
        if let author = author, !author.isEmpty {
            headerLines.append("# Author: \(author)")
        }
        if let copyright = copyright, !copyright.isEmpty {
            headerLines.append("# Copyright: \(copyright)")
        }
        let updated = headerLines.joined(separator: "\n") + "\n" + original
        try updated.write(to: fileUrl, atomically: true, encoding: .utf8)
    }

    private static func injectUSDAStageMetadata(to fileUrl: URL, author: String?, copyright: String?) throws {
        var content = try String(contentsOf: fileUrl, encoding: .utf8)
        let metaBlock = buildUSDAMetadataEntries(author: author, copyright: copyright)

        if let openParen = content.range(of: "(\n") {
            content.insert(contentsOf: metaBlock + "\n", at: openParen.upperBound)
        } else if let firstNewline = content.firstIndex(of: "\n") {
            let header = "(\n\(metaBlock)\n)\n"
            content.insert(contentsOf: header, at: content.index(after: firstNewline))
        }
        try content.write(to: fileUrl, atomically: true, encoding: .utf8)
    }

    private static func embedInUSDZ(usdzUrl: URL, author: String?, copyright: String?) throws {
        let fm = FileManager.default
        let tempWork = fm.temporaryDirectory.appendingPathComponent("hp_meta_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempWork, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempWork) }

        // Unzip existing .usdz archive
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", usdzUrl.path, "-d", tempWork.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else { return }

        let extracted = try fm.contentsOfDirectory(at: tempWork, includingPropertiesForKeys: nil)
        guard let rootUsd = extracted.first(where: { ["usdc", "usda", "usd"].contains($0.pathExtension.lowercased()) }) else {
            return
        }

        // Create lightweight root .usda wrapper carrying stage metadata + subLayering the RealityKit mesh
        let metaEntries = buildUSDAMetadataEntries(author: author, copyright: copyright)
        let wrapperUSDA = """
        #usda 1.0
        (
        \(metaEntries)
            defaultPrim = "Root"
            metersPerUnit = 1
            upAxis = "Y"
            subLayers = [
                @./\(rootUsd.lastPathComponent)@
            ]
        )
        """
        let wrapperUrl = tempWork.appendingPathComponent("stamped_root.usda")
        try wrapperUSDA.write(to: wrapperUrl, atomically: true, encoding: .utf8)

        // Repackage into .usdz using macOS's built-in usdzip (maintains 64-byte alignment)
        let newUsdz = tempWork.appendingPathComponent("stamped.usdz")
        let allItems = ["stamped_root.usda"] + extracted.map { $0.lastPathComponent }
        let usdzip = Process()
        usdzip.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        usdzip.currentDirectoryURL = tempWork
        usdzip.arguments = ["usdzip", "stamped.usdz"] + allItems
        try usdzip.run()
        usdzip.waitUntilExit()

        if usdzip.terminationStatus == 0, fm.fileExists(atPath: newUsdz.path) {
            try fm.removeItem(at: usdzUrl)
            try fm.moveItem(at: newUsdz, to: usdzUrl)
        }
    }

    private static func buildUSDAMetadataEntries(author: String?, copyright: String?) -> String {
        let esc = { (s: String) in s.replacingOccurrences(of: "\"", with: "\\\"") }
        var docParts = ["Created by \(generatorTag)"]
        var customData = ["        string generator = \"\(esc(generatorTag))\""]

        if let author = author, !author.isEmpty {
            docParts.append("Author: \(author)")
            customData.append("        string author = \"\(esc(author))\"")
        }
        if let copyright = copyright, !copyright.isEmpty {
            docParts.append("Copyright: \(copyright)")
            customData.append("        string copyright = \"\(esc(copyright))\"")
        }

        return """
            doc = "\(esc(docParts.joined(separator: " | ")))"
            customLayerData = {
        \(customData.joined(separator: "\n"))
            }
        """
    }
}

// MARK: - Main

// Run the program until completion.

if #available(macOS 12.0, *) {
    HelloPhotogrammetry.main(ConfigLoader.mergedArguments())
} else {
    fatalError("Requires minimum macOS 12.0!")
}
