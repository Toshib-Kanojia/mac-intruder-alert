// Writes current location + Wi-Fi name to a file. Usage: locate <output.txt>
// Output lines: lat=, lon=, acc= (metres), ssid=
import CoreLocation
import CoreWLAN
import Foundation

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "location.txt"
func log(_ m: String) { FileHandle.standardError.write((m + "\n").data(using: .utf8)!) }

final class Locator: NSObject, CLLocationManagerDelegate {
    let mgr = CLLocationManager()
    var best: CLLocation?
    var done = false
    func start() {
        mgr.delegate = self
        mgr.desiredAccuracy = kCLLocationAccuracyBest
        log("location auth status: \(mgr.authorizationStatus.rawValue)")
        let firstRun = mgr.authorizationStatus == .notDetermined
        if firstRun { mgr.requestAlwaysAuthorization() }
        mgr.startUpdatingLocation()
        // first run: leave time to answer the permission prompt
        DispatchQueue.main.asyncAfter(deadline: .now() + (firstRun ? 90 : 10)) { self.finish() }
    }
    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        for l in locs where best == nil || l.horizontalAccuracy < best!.horizontalAccuracy { best = l }
        if let b = best, b.horizontalAccuracy <= 100 { finish() }
    }
    func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {
        log("location error: \(e)")
        if m.authorizationStatus == .denied || m.authorizationStatus == .restricted { finish() }
    }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        log("location auth changed: \(m.authorizationStatus.rawValue)")
        m.startUpdatingLocation()
    }
    func finish() {
        if done { return }; done = true
        var s = ""
        if let b = best {
            s += String(format: "lat=%.5f\nlon=%.5f\nacc=%.0f\n", b.coordinate.latitude, b.coordinate.longitude, b.horizontalAccuracy)
        }
        if let ssid = CWWiFiClient.shared().interface()?.ssid() { s += "ssid=\(ssid)\n" }
        try? s.write(toFile: out, atomically: true, encoding: .utf8)
        exit(0)
    }
}

let loc = Locator()
loc.start()
RunLoop.main.run()
