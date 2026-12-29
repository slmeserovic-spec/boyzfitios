import AVFoundation
import CoreLocation
import Foundation

/// Süren koşu: GPS, süre, mesafe ve kilometre anonsu. Hepsi ana iş parçacığında çalışır.
/// Kurallar Android'deki RunService.kt ile aynı.
final class Recorder: NSObject, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate {
    private enum State: Int { case ready = 0, running, paused }

    /// Uygulama kapanırsa koşu kaybolmasın diye diske yazılan hali.
    private struct Saved: Codable {
        var meters: Double
        var seconds: Double
        var segments: [[[Double]]]
    }

    private let gps = CLLocationManager()
    private let voice = AVSpeechSynthesizer()
    private var ding: AVAudioPlayer?
    private var state = State.ready
    private var meters = 0.0
    private var banked = 0.0
    private var since = Date()
    private var segments: [[[Double]]] = []
    private var last: CLLocation?
    private var here: CLLocation?
    private var savedAt = Date.distantPast

    override init() {
        super.init()
        gps.delegate = self
        gps.desiredAccuracy = kCLLocationAccuracyBest
        gps.distanceFilter = kCLDistanceFilterNone
        gps.activityType = .fitness
        gps.pausesLocationUpdatesAutomatically = false
        voice.delegate = self
        ding = try? AVAudioPlayer(data: Recorder.dingSound())
        ding?.prepareToPlay()
        if let d = Store.read("bf_live"), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            state = .paused
            meters = s.meters
            banked = s.seconds
            segments = s.segments
        }
    }

    private var elapsed: Double { banked + (state == .running ? Date().timeIntervalSince(since) : 0) }

    private var allowed: Bool {
        let ok = gps.authorizationStatus == .authorizedWhenInUse || gps.authorizationStatus == .authorizedAlways
        return ok && gps.accuracyAuthorization == .fullAccuracy
    }

    // MARK: Uygulama öne gelince / arkaya gidince

    func foreground() {
        if gps.authorizationStatus == .notDetermined {
            gps.requestWhenInUseAuthorization()
        } else {
            gps.startUpdatingLocation()
        }
    }

    func background() {
        keep()
        if state != .running { gps.stopUpdatingLocation() } // koşu yoksa pil harcama
    }

    // MARK: Arayüzün kullandıkları

    func poll(_ seg: Int, _ pt: Int) -> String {
        var fresh: [[[Double]]] = []
        if seg < segments.count {
            for i in seg..<segments.count {
                fresh.append(i == seg ? Array(segments[i].dropFirst(pt)) : segments[i])
            }
        }
        var o: [String: Any] = ["st": state.rawValue, "sec": Int(elapsed), "m": meters, "si": seg, "n": fresh]
        if let h = here { o["here"] = [h.coordinate.latitude, h.coordinate.longitude] }
        guard let d = try? JSONSerialization.data(withJSONObject: o) else { return "null" }
        return String(decoding: d, as: UTF8.self)
    }

    func toggle() -> String {
        if state == .running {
            pause()
            return "ok"
        }
        guard allowed else {
            if gps.authorizationStatus == .notDetermined { gps.requestWhenInUseAuthorization() }
            return "izin"
        }
        segments.append([])
        last = nil
        since = Date()
        state = .running
        gps.allowsBackgroundLocationUpdates = true // ekran kilitliyken de sürsün
        gps.showsBackgroundLocationIndicator = true
        gps.startUpdatingLocation()
        keep()
        return "ok"
    }

    func finish(_ seg: Int, _ pt: Int) -> String {
        if state == .running { pause() }
        let result = poll(seg, pt)
        state = .ready
        meters = 0
        banked = 0
        segments = []
        last = nil
        keep()
        return result
    }

    private func pause() {
        banked = elapsed
        state = .paused
        gps.allowsBackgroundLocationUpdates = false
        keep()
    }

    private func keep() {
        savedAt = Date()
        guard state != .ready else {
            Store.remove("bf_live")
            return
        }
        if let d = try? JSONEncoder().encode(Saved(meters: meters, seconds: elapsed, segments: segments)) {
            Store.write("bf_live", d)
        }
    }

    // MARK: GPS

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for l in locations { add(l) }
    }

    private func add(_ l: CLLocation) {
        guard l.horizontalAccuracy >= 0, abs(l.timestamp.timeIntervalSinceNow) < 30 else { return }
        if l.horizontalAccuracy > 25 {
            if here == nil { here = l }
            return
        }
        here = l
        guard state == .running, l.timestamp >= since else { return }
        let step = last.map { l.distance(from: $0) } ?? 0
        if last != nil && step < 4 { return } // dururken titreyen konumu sayma
        let before = Int(meters / 1000)
        meters += step
        last = l
        segments[segments.count - 1].append([l.coordinate.latitude, l.coordinate.longitude])
        let n = Int(meters / 1000)
        if n > before { announce(n, pace: Int(elapsed / (meters / 1000))) }
        if Date().timeIntervalSince(savedAt) > 10 { keep() }
    }

    // MARK: Kilometre sesi ve anons

    private func announce(_ n: Int, pace: Int) {
        let audio = AVAudioSession.sharedInstance()
        // Müzik kapanmaz, anons süresince kısılır
        try? audio.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? audio.setActive(true)
        ding?.currentTime = 0
        ding?.play()
        let u = AVSpeechUtterance(string: "\(n) kilometre. Tempo \(pace / 60) dakika \(pace % 60) saniye.")
        u.voice = AVSpeechSynthesisVoice(language: "tr-TR")
        u.preUtteranceDelay = 0.7
        voice.speak(u)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Ön izlemedeki iki notalı ses, WAV olarak.
    private static func dingSound() -> Data {
        let rate = 44100
        let count = rate * 6 / 10
        var pcm = Data(capacity: count * 2)
        func note(_ hz: Double, _ x: Double) -> Double {
            if x < 0 { return 0 }
            return sin(2 * Double.pi * hz * x) * min(1, x / 0.01) * exp(-x * 12)
        }
        for i in 0..<count {
            let t = Double(i) / Double(rate)
            let tail = min(1, (0.6 - t) / 0.03)
            let v = (note(784, t) + note(1175, t - 0.14)) * tail * 0.4
            let sample = Int16(max(-1, min(1, v)) * 32767)
            withUnsafeBytes(of: sample.littleEndian) { pcm.append(contentsOf: $0) }
        }
        var wav = Data()
        func text(_ s: String) { wav.append(contentsOf: Array(s.utf8)) }
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { wav.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { wav.append(contentsOf: $0) } }
        text("RIFF"); u32(36 + pcm.count); text("WAVEfmt "); u32(16); u16(1); u16(1)
        u32(rate); u32(rate * 2); u16(2); u16(16); text("data"); u32(pcm.count)
        wav.append(pcm)
        return wav
    }
}

/// Koşular ve profil uygulamanın kendi klasöründe, JSON olarak durur.
enum Store {
    private static let keys: Set<String> = ["bf_runs", "bf_prefs", "bf_live"]

    private static func url(_ key: String) -> URL? {
        guard keys.contains(key),
              let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        return dir.appendingPathComponent(key + ".json")
    }

    static func read(_ key: String) -> Data? { url(key).flatMap { try? Data(contentsOf: $0) } }

    static func write(_ key: String, _ d: Data) {
        // Ekran kilitliyken de yazılabilsin
        if let u = url(key) { try? d.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }

    static func remove(_ key: String) { if let u = url(key) { try? FileManager.default.removeItem(at: u) } }
}
