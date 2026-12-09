import ReplayKit
import CoreImage
import ImageIO
import UIKit

/// ReplayKit broadcast extension. iOS hands us every screen frame here while
/// "PhoneMirror" is selected in the Screen Broadcast menu. We shrink each frame,
/// JPEG-encode it and push it to the PC over USB (via FrameServer).
class SampleHandler: RPBroadcastSampleHandler {

    /// Longest side of the image sent to the PC, in pixels. Raise for sharper text,
    /// lower for smoother motion on older phones.
    private let maxLongSide: CGFloat = 1600
    /// JPEG quality 0...1
    private let jpegQuality: CGFloat = 0.7
    /// Frame cap
    private let maxFPS: Double = 30

    private let server = FrameServer(port: 7878)
    private let ciContext = CIContext(options: [.cacheIntermediates: false,
                                                .useSoftwareRenderer: false])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private var lastFrameTime: CFTimeInterval = 0

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        do {
            try server.start()
        } catch {
            let err = NSError(domain: "PhoneMirror", code: 1, userInfo: [
                NSLocalizedFailureReasonErrorKey: "Could not open USB port 7878: \(error.localizedDescription)"
            ])
            finishBroadcastWithError(err)
        }
    }

    override func broadcastPaused() {}
    override func broadcastResumed() {}

    override func broadcastFinished() {
        server.stop()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer,
                                      with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }

        // Throttle to maxFPS.
        let now = CACurrentMediaTime()
        guard now - lastFrameTime >= (1.0 / maxFPS) - 0.002 else { return }

        // Skip encoding work while the previous frame is still going out over USB.
        if server.isBusy { return }
        // With no PC connected, only refresh the cached frame twice a second (saves
        // battery) so a PC that connects later immediately gets a picture.
        if !server.hasClient && now - lastFrameTime < 0.5 { return }
        lastFrameTime = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        var orientation = CGImagePropertyOrientation.up
        if let value = CMGetAttachment(sampleBuffer,
                                       key: RPVideoSampleOrientationKey as CFString,
                                       attachmentModeOut: nil) as? NSNumber,
           let o = CGImagePropertyOrientation(rawValue: value.uint32Value) {
            orientation = o
        }

        autoreleasepool {
            var image = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
            // Move to origin (oriented() can leave a non-zero origin).
            image = image.transformed(by: CGAffineTransform(translationX: -image.extent.origin.x,
                                                            y: -image.extent.origin.y))
            let longSide = max(image.extent.width, image.extent.height)
            if longSide > maxLongSide {
                let s = maxLongSide / longSide
                image = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
            }
            let options: [CIImageRepresentationOption: Any] = [
                CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): jpegQuality
            ]
            if let jpeg = ciContext.jpegRepresentation(of: image,
                                                       colorSpace: colorSpace,
                                                       options: options) {
                server.submit(frame: jpeg)
            }
        }
    }
}
