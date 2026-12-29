import CoreMedia
import ScreenCaptureKit

struct SyncError: Error, CustomStringConvertible {
    let description: String
}

final class ScreenCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label: "screen-capture")
    private let onFrame: (CMSampleBuffer) -> Void
    private let onStop: (Error) -> Void
    private var stream: SCStream?

    init(onFrame: @escaping (CMSampleBuffer) -> Void, onStop: @escaping (Error) -> Void) {
        self.onFrame = onFrame
        self.onStop = onStop
    }

    func start(displayNumber: Int, interval: Double) async throws {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(16, &displayIDs, &displayCount)
        guard (1...max(1, Int(displayCount))).contains(displayNumber),
              let display = try await SCShareableContent.current.displays
                  .first(where: { $0.displayID == displayIDs[displayNumber - 1] })
        else { throw SyncError(description: "Display \(displayNumber) not found; \(displayCount) connected.") }

        let configuration = SCStreamConfiguration()
        configuration.width = sampleWidth * captureScale
        configuration.height = sampleHeight * captureScale
        configuration.preservesAspectRatio = false
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.showsCursor = false
        configuration.minimumFrameInterval = CMTime(seconds: interval, preferredTimescale: 1000)

        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []),
                              configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        try? await stream?.stopCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.imageBuffer != nil else { return }
        onFrame(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStop(error)
    }
}
