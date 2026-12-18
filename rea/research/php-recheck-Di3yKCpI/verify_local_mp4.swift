// macOS only. Read and decode a local file; no playback, writes, or remote URLs.
import Foundation
import AVFoundation
import CoreMedia
import CoreVideo

enum CheckError: Error {
    case invalidPath, notPlayable, missingTracks, readerFailed, emptyOutput
}

func decode(_ asset: AVURLAsset, _ track: AVAssetTrack, _ kind: AVMediaType) throws -> (Int, Double) {
    let reader = try AVAssetReader(asset: asset)
    let options: [String: Any] = kind == .video
        ? [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        : [AVFormatIDKey: kAudioFormatLinearPCM]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: options)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw CheckError.readerFailed }
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? CheckError.readerFailed }
    var count = 0
    var endTime = 0.0
    while try autoreleasepool(invoking: { () throws -> Bool in
        guard let buffer = output.copyNextSampleBuffer() else { return false }
        guard CMSampleBufferDataIsReady(buffer) else { throw CheckError.readerFailed }
        if kind == .video && CMSampleBufferGetImageBuffer(buffer) == nil { throw CheckError.readerFailed }
        if kind == .audio && CMSampleBufferGetNumSamples(buffer) == 0 { throw CheckError.readerFailed }
        count += 1
        let pts = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        let duration = CMSampleBufferGetDuration(buffer).seconds
        if pts.isFinite { endTime = max(endTime, pts + (duration.isFinite ? duration : 0)) }
        return true
    }) {}
    guard reader.status == .completed else { throw reader.error ?? CheckError.readerFailed }
    guard count > 0 else { throw CheckError.emptyOutput }
    return (count, endTime)
}

guard CommandLine.arguments.count == 2 else { throw CheckError.invalidPath }
let url = URL(fileURLWithPath: CommandLine.arguments[1])
guard url.pathExtension.lowercased() == "mp4", FileManager.default.isReadableFile(atPath: url.path) else {
    throw CheckError.invalidPath
}
let asset = AVURLAsset(url: url)
let duration = try await asset.load(.duration).seconds
guard try await asset.load(.isPlayable), duration.isFinite, duration > 0 else { throw CheckError.notPlayable }
guard let video = try await asset.loadTracks(withMediaType: .video).first,
      let audio = try await asset.loadTracks(withMediaType: .audio).first else { throw CheckError.missingTracks }
let size = try await video.load(.naturalSize)
let (frames, videoEnd) = try decode(asset, video, .video)
let (buffers, audioEnd) = try decode(asset, audio, .audio)
let result: [String:Any] = [
    "local_only":true, "isPlayable":true, "duration_seconds":duration,
    "width":Int(size.width), "height":Int(size.height), "decoded_video_frames":frames,
    "decoded_audio_buffers":buffers, "video_end":videoEnd, "audio_end":audioEnd,
    "both_readers_completed":true
]
let json = try JSONSerialization.data(withJSONObject: result, options:[.prettyPrinted,.sortedKeys])
print(String(decoding:json,as:UTF8.self))
