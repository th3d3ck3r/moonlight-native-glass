import AVFoundation
import Foundation
import VideoToolbox

/// Original Stream Quality recordings copy the host's video, and hosts send very
/// few keyframes. A player can only start decoding at a keyframe, so seeking in
/// a long recording has to decode minutes of video first.
///
/// The recorder marks each finished original-quality movie with an extended
/// attribute and posts a notification as soon as the recording stops. This
/// then re-saves marked movies with a keyframe every two seconds, one file at a
/// time, and swaps the new file in only after it is complete and readable.
/// While a stream is still running the work is paced to at most twice real
/// time at background priority, so it leaves the hardware decoder and encoder
/// mostly to the stream; after the stream ends it runs at full speed. Anything
/// left over (for example after a quit) is picked up at the next launch.
final class RecordingSeekOptimizer {
    static let shared = RecordingSeekOptimizer()
    static let marker = "com.moonlightlg.needs-seek-optimization"
    static let infoAttribute = "com.moonlightlg.info"
    static let keepAttribute = "com.moonlightlg.keep"
    /// Posted on the main queue: userInfo "path" (String) and "progress" (Double, 0...1; absent when done).
    static let progressChanged = Notification.Name("MoonlightLG.RecordingSeekOptimizer.progress")
    private static let keyframeSeconds = 2

    private let queue = DispatchQueue(label: "MoonlightLG.RecordingSeekOptimizer", qos: .background)
    private let lock = NSLock()
    private var cancelled = false
    private var running = false
    private var streaming = false
    private static let streamingSpeed = 2.0 // media seconds per wall-clock second while streaming
    private var finishedObserver: NSObjectProtocol?

    private init() {
        finishedObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.moonlightlg.recordingFinished"), object: nil, queue: nil) { [weak self] _ in
            self?.resume()
        }
    }

    /// Called when a stream starts or ends; work continues either way, paced while streaming.
    func setStreaming(_ value: Bool) { lock.lock(); streaming = value; lock.unlock() }
    private var isStreaming: Bool { lock.lock(); defer { lock.unlock() }; return streaming }

    private var defaults: UserDefaults? { UserDefaults(suiteName: "com.moonlight-stream.NativeGlass.Recording") }
    var enabled: Bool { defaults?.object(forKey: "seekOptimize") as? Bool ?? true }
    var directory: URL {
        if let path = defaults?.string(forKey: "directory"), !path.isEmpty { return URL(fileURLWithPath: path, isDirectory: true) }
        return FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("MoonlightLG", isDirectory: true)
    }

    /// Starts (or continues) re-saving any marked recordings.
    func resume() {
        guard enabled else { return }
        lock.lock(); cancelled = false
        let start = !running; running = true
        lock.unlock()
        guard start else { return }
        queue.async { [self] in
            removeAbandonedTemporaryFiles()
            // Each file is attempted once per pass, even if its marker could not be cleared.
            var attempted = Set<URL>()
            while !isCancelled, let next = pendingMovies().first(where: { !attempted.contains($0) }) {
                attempted.insert(next)
                optimize(next)
            }
            lock.lock(); running = false; lock.unlock()
        }
    }

    /// Call when the app quits. Keeps markers so the work resumes next launch.
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }

    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// A quit during optimization can leave a partial hidden file behind.
    private func removeAbandonedTemporaryFiles() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(".MoonlightLG-seekable-") {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func pendingMovies() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension.lowercased() == "mov" && !$0.lastPathComponent.hasPrefix(".") && Self.hasMarker($0) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func hasMarker(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return getxattr(path, marker, nil, 0, 0, 0) >= 0
        }
    }
    private static func removeMarker(_ url: URL) {
        _ = url.withUnsafeFileSystemRepresentation { path in path.map { removexattr($0, marker, 0) } }
    }

    private func report(_ source: URL, _ progress: Double?) {
        var info: [String: Any] = ["path": source.path]
        if let progress { info["progress"] = progress }
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.progressChanged, object: nil, userInfo: info) }
    }

    static func readAttribute(_ url: URL, _ name: String) -> Data? {
        url.withUnsafeFileSystemRepresentation { path -> Data? in
            guard let path else { return nil }
            let length = getxattr(path, name, nil, 0, 0, 0)
            guard length > 0 else { return nil }
            var data = Data(count: length)
            let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, length, 0, 0) }
            return read == length ? data : nil
        }
    }
    static func writeAttribute(_ url: URL, _ name: String, _ data: Data) {
        _ = url.withUnsafeFileSystemRepresentation { path in
            data.withUnsafeBytes { bytes in path.map { setxattr($0, name, bytes.baseAddress, data.count, 0, 0) } }
        }
    }

    private func optimize(_ source: URL) {
        report(source, 0)
        defer { report(source, nil) }
        // Keep the host/game labels and the Keep mark that the library reads.
        let labels = Self.readAttribute(source, Self.infoAttribute)
        let kept = Self.readAttribute(source, Self.keepAttribute)
        let temporary = source.deletingLastPathComponent()
            .appendingPathComponent(".MoonlightLG-seekable-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: temporary) }
        switch reencode(source, to: temporary) {
        case .cancelled:
            return // Marker stays; the work resumes at the next launch.
        case .failed(let reason):
            NSLog("MoonlightLG: seek optimization skipped for %@: %@", source.lastPathComponent, reason)
            Self.removeMarker(source) // Keep the original as-is and do not retry forever.
        case .finished:
            // Confirm the new movie is readable and complete before replacing.
            let original = AVURLAsset(url: source), result = AVURLAsset(url: temporary)
            let difference = abs(CMTimeGetSeconds(original.duration) - CMTimeGetSeconds(result.duration))
            guard result.isReadable, CMTimeGetSeconds(result.duration) > 0, difference < 1.5 else {
                NSLog("MoonlightLG: seek optimization result for %@ failed verification", source.lastPathComponent)
                Self.removeMarker(source); return
            }
            do {
                _ = try FileManager.default.replaceItemAt(source, withItemAt: temporary)
                Self.removeMarker(source)
                if let labels { Self.writeAttribute(source, Self.infoAttribute, labels) }
                if let kept { Self.writeAttribute(source, Self.keepAttribute, kept) }
            } catch {
                NSLog("MoonlightLG: could not replace %@: %@", source.lastPathComponent, error.localizedDescription)
                Self.removeMarker(source)
            }
        }
    }

    private enum Outcome { case finished, cancelled, failed(String) }

    private func reencode(_ source: URL, to output: URL) -> Outcome {
        let asset = AVURLAsset(url: source)
        guard let videoTrack = asset.tracks(withMediaType: .video).first else { return .failed("no video track") }
        guard let sourceFormat = videoTrack.formatDescriptions.first.map({ $0 as! CMFormatDescription }) else { return .failed("no video format") }
        let audioTrack = asset.tracks(withMediaType: .audio).first

        // Keep the original codec, size, HDR/color and frame rate.
        let subtype = CMFormatDescriptionGetMediaSubType(sourceFormat)
        let hevc = subtype == kCMVideoCodecType_HEVC
        let transfer = CMFormatDescriptionGetExtension(sourceFormat, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        let hdr = hevc && (transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
                           || transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String))
        let size = CMVideoFormatDescriptionGetDimensions(sourceFormat)
        let bits = (CMFormatDescriptionGetExtension(sourceFormat, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? NSNumber)?.intValue ?? 8
        let tenBit = hevc && (hdr || bits >= 10)
        let nominal = Double(videoTrack.nominalFrameRate)
        let fps = nominal.isFinite && nominal >= 1 ? nominal : 60
        // Regular keyframes cost bits; give the encoder headroom over the source.
        let sourceRate = Double(videoTrack.estimatedDataRate)
        let bitrate = min(250_000_000, max(20_000_000, sourceRate * 1.5))

        let reader: AVAssetReader, writer: AVAssetWriter
        do {
            reader = try AVAssetReader(asset: asset)
            writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        } catch { return .failed(error.localizedDescription) }

        let pixelFormat = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { return .failed("cannot decode video") }
        reader.add(videoOutput)

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoMaxKeyFrameIntervalDurationKey: Self.keyframeSeconds,
            AVVideoMaxKeyFrameIntervalKey: Int((fps * Double(Self.keyframeSeconds)).rounded()),
            AVVideoExpectedSourceFrameRateKey: fps,
        ]
        if tenBit { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
        var videoSettings: [String: Any] = [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: compression,
        ]
        if let primaries = CMFormatDescriptionGetExtension(sourceFormat, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String,
           let transfer,
           let matrix = CMFormatDescriptionGetExtension(sourceFormat, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String {
            videoSettings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: primaries,
                AVVideoTransferFunctionKey: transfer,
                AVVideoYCbCrMatrixKey: matrix,
            ]
        }
        // Keep the host, game and date labels written by the recorder.
        writer.metadata = asset.metadata
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else { return .failed("encoder does not support this format") }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = videoTrack.preferredTransform
        guard writer.canAdd(videoInput) else { return .failed("cannot add video encoder") }
        writer.add(videoInput)

        // Audio is already AAC: copy it unchanged.
        var audioOutput: AVAssetReaderTrackOutput?, audioInput: AVAssetWriterInput?
        if let audioTrack {
            let readerOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            let hint = audioTrack.formatDescriptions.first.map { $0 as! CMFormatDescription }
            let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: hint)
            writerInput.expectsMediaDataInRealTime = false
            if reader.canAdd(readerOutput), writer.canAdd(writerInput) {
                reader.add(readerOutput); writer.add(writerInput)
                audioOutput = readerOutput; audioInput = writerInput
            }
        }

        guard reader.startReading() else { return .failed(reader.error?.localizedDescription ?? "cannot read movie") }
        guard writer.startWriting() else { reader.cancelReading(); return .failed(writer.error?.localizedDescription ?? "cannot write movie") }
        let starts = [videoTrack.timeRange.start] + (audioInput != nil ? [audioTrack!.timeRange.start] : [])
        writer.startSession(atSourceTime: starts.filter { $0.isNumeric }.min() ?? .zero)

        // AVAssetWriter interleaves tracks, so each track is fed from its own queue.
        let group = DispatchGroup()
        let total = CMTimeGetSeconds(asset.duration)
        let origin = CMTimeGetSeconds(videoTrack.timeRange.start)
        var lastReport = 0.0
        func pump(_ readerOutput: AVAssetReaderTrackOutput, into writerInput: AVAssetWriterInput, label: String) {
            group.enter()
            let feed = DispatchQueue(label: "MoonlightLG.RecordingSeekOptimizer.\(label)", qos: .background)
            var finished = false
            var pacedFrom: (media: Double, wall: Double)?
            writerInput.requestMediaDataWhenReady(on: feed) { [self] in
                guard !finished else { return }
                while writerInput.isReadyForMoreMediaData {
                    if isCancelled { finished = true; writerInput.markAsFinished(); group.leave(); return }
                    guard let sample = readerOutput.copyNextSampleBuffer() else {
                        finished = true; writerInput.markAsFinished(); group.leave(); return
                    }
                    // While a stream runs, keep this at most twice real time so the
                    // live stream keeps priority on the decoder and encoder.
                    let media = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                    if label == "video", total > 0, media.isFinite {
                        let now = ProcessInfo.processInfo.systemUptime
                        if now - lastReport >= 0.5 {
                            lastReport = now
                            report(source, min(1, max(0, (media - (origin.isFinite ? origin : 0)) / total)))
                        }
                    }
                    if isStreaming, media.isFinite {
                        let now = ProcessInfo.processInfo.systemUptime
                        if let start = pacedFrom {
                            let ahead = (media - start.media) / Self.streamingSpeed - (now - start.wall)
                            if ahead > 0.005 { Thread.sleep(forTimeInterval: min(ahead, 0.5)) }
                        } else {
                            pacedFrom = (media: media, wall: now)
                        }
                    } else {
                        pacedFrom = nil
                    }
                    if !writerInput.append(sample) {
                        finished = true; writerInput.markAsFinished(); group.leave(); return
                    }
                }
            }
        }
        pump(videoOutput, into: videoInput, label: "video")
        if let audioOutput, let audioInput { pump(audioOutput, into: audioInput, label: "audio") }
        // If one track fails or the work is cancelled, the other track's
        // callback may never run again; poll instead of waiting forever.
        while group.wait(timeout: .now() + 1) == .timedOut {
            if isCancelled || writer.status == .failed || reader.status == .failed { break }
        }

        if isCancelled {
            reader.cancelReading(); writer.cancelWriting()
            return .cancelled
        }
        if reader.status == .failed {
            writer.cancelWriting()
            return .failed(reader.error?.localizedDescription ?? "reading failed")
        }
        if writer.status == .failed {
            reader.cancelReading()
            return .failed(writer.error?.localizedDescription ?? "writing failed")
        }
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        return writer.status == .completed ? .finished : .failed(writer.error?.localizedDescription ?? "could not finish movie")
    }
}
