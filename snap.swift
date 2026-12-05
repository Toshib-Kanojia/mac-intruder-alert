// Takes one silent photo from the default camera. Usage: snap <output.jpg>
import AVFoundation
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "snap.jpg"

final class Grabber: NSObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    let output = AVCapturePhotoOutput()
    func run() {
        guard let dev = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: dev) else { fail("no camera") }
        session.sessionPreset = .photo
        session.addInput(input); session.addOutput(output)
        session.startRunning()
        // let exposure settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }
    func photoOutput(_ o: AVCapturePhotoOutput, didFinishProcessingPhoto p: AVCapturePhoto, error: Error?) {
        guard let data = p.fileDataRepresentation(),
              let rep = NSBitmapImageRep(data: data),
              let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { fail("capture failed") }
        try? jpg.write(to: URL(fileURLWithPath: out))
        session.stopRunning(); exit(0)
    }
}
func fail(_ m: String) -> Never { FileHandle.standardError.write((m + "\n").data(using: .utf8)!); exit(1) }

FileHandle.standardError.write("camera auth status: \(AVCaptureDevice.authorizationStatus(for: .video).rawValue)\n".data(using: .utf8)!)
AVCaptureDevice.requestAccess(for: .video) { ok in
    if !ok { fail("camera permission denied") }
    DispatchQueue.main.async { Grabber.shared.run() }
}
extension Grabber { static let shared = Grabber() }
// first run: leave time to answer the permission prompt
let firstRun = AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
DispatchQueue.main.asyncAfter(deadline: .now() + (firstRun ? 90 : 15)) { fail("timeout") }
RunLoop.main.run()
