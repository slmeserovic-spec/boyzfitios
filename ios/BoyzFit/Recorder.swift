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
        var laps: [Double]?
        var plan: [Int]?
        var bmr: Int?
    }

    private let gps = CLLocationManager()
    private let voice = AVSpeechSynthesizer()
    private var ding: AVAudioPlayer?
    private var lowDing: AVAudioPlayer? // yürüyüşe geçerken, bir oktav pes
    private var muted = false
    private var bmr = 0 // günlük temel enerji, kaloriyi arayüzle aynı hesaplamak için
    private var shownAt = Date.distantPast
    private var state = State.ready
    private var meters = 0.0
    private var banked = 0.0
    private var since = Date()
    private var segments: [[[Double]]] = []
    private var last: CLLocation?
    private var here: CLLocation?
    private var savedAt = Date.distantPast
    private var laps: [Double] = [] // her kilometrenin tamamlandığı saniye
    private var lastAt = 0.0
    private var plan = [0, 0, 0] // koş, yürü (saniye), tekrar; tekrar 0 ise serbest koşu
    private var cue = -1
    private var ticker: Timer?
    private var speaking = 0

    override init() {
        super.init()
        gps.delegate = self
        gps.desiredAccuracy = kCLLocationAccuracyBest
        gps.distanceFilter = kCLDistanceFilterNone
        gps.activityType = .fitness
        gps.pausesLocationUpdatesAutomatically = false
        voice.delegate = self
        ding = try? AVAudioPlayer(data: Recorder.dingSound(pitch: 1))
        lowDing = try? AVAudioPlayer(data: Recorder.dingSound(pitch: 0.5))
        ding?.prepareToPlay()
        lowDing?.prepareToPlay()
        if let d = Store.read("bf_live"), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            state = .paused
            meters = s.meters
            banked = s.seconds
            segments = s.segments
            laps = s.laps ?? []
            if let p = s.plan, p.count == 3 { plan = p }
            bmr = s.bmr ?? 0
            cue = phase()
        }
    }

    private var elapsed: Double { banked + (state == .running ? Date().timeIntervalSince(since) : 0) }

    private var allowed: Bool {
        let ok = gps.authorizationStatus == .authorizedWhenInUse || gps.authorizationStatus == .authorizedAlways
        return ok && gps.accuracyAuthorization == .fullAccuracy
    }

    // MARK: Uygulama öne gelince / arkaya gidince

    func foreground() {
        showOnLockScreen()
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
        var o: [String: Any] = ["st": state.rawValue, "sec": Int(elapsed), "m": meters, "si": seg, "n": fresh,
                                "k": laps.map { ($0 * 10).rounded() / 10 }, "p": plan]
        if let h = here { o["here"] = [h.coordinate.latitude, h.coordinate.longitude] }
        guard let d = try? JSONSerialization.data(withJSONObject: o) else { return "null" }
        return String(decoding: d, as: UTF8.self)
    }

    func who(_ bmr: Int) { self.bmr = bmr }

    func setPlan(_ run: Int, _ walk: Int, _ reps: Int) {
        if state == .ready { plan = run > 0 && walk > 0 ? [run, walk, reps] : [0, 0, 0] }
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
        startTicker()
        keep()
        showOnLockScreen()
        return "ok"
    }

    func finish(_ seg: Int, _ pt: Int) -> String {
        if state == .running { pause() }
        let result = poll(seg, pt)
        state = .ready
        meters = 0
        banked = 0
        segments = []
        laps = []
        plan = [0, 0, 0]
        cue = -1
        last = nil
        keep()
        showOnLockScreen()
        return result
    }

    private func pause() {
        banked = elapsed
        state = .paused
        ticker?.invalidate()
        ticker = nil
        gps.allowsBackgroundLocationUpdates = false
        keep()
        showOnLockScreen()
    }

    private func keep() {
        savedAt = Date()
        guard state != .ready else {
            Store.remove("bf_live")
            return
        }
        if let d = try? JSONEncoder().encode(Saved(meters: meters, seconds: elapsed, segments: segments, laps: laps, plan: plan, bmr: bmr)) {
            Store.write("bf_live", d)
        }
    }

    // MARK: Kilit ekranı

    private func showOnLockScreen() {
        guard #available(iOS 16.2, *) else { return }
        shownAt = Date()
        guard state != .ready else {
            LockScreen.end()
            return
        }
        let s = Int(elapsed)
        let pace = meters > 20 ? Int(Double(s) / (meters / 1000)) : -1
        LockScreen.show(RunAttributes.ContentState(
            start: Date().addingTimeInterval(-elapsed), running: state == .running, seconds: s,
            km: String(format: "%.2f", meters / 1000).replacingOccurrences(of: ".", with: ","),
            pace: pace < 0 ? "–:––" : String(format: "%d:%02d", pace / 60, pace % 60), kcal: kcal(s)))
    }

    /// Arayüzdeki burn() ile aynı: 6-8 km/sa arasında yürüyüşten koşuya yumuşak geçiş
    private func kcal(_ s: Int) -> Int {
        guard s > 0 else { return 0 }
        let v = meters / (Double(s) / 60)
        let t = min(1, max(0, (v * 0.06 - 6) / 2))
        let met = 1 + v / (35 / (1 + t))
        return Int(Double(bmr) / 24 * met * Double(s) / 3600)
    }

    // MARK: Aralıklı koşu

    private func startTicker() {
        guard plan[2] > 0 else { return }
        ticker?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.checkCue() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        checkCue()
    }

    /// Çift sayılar koş, tek sayılar yürü; sonuncusu bitiş. Plan yoksa -1.
    private func phase() -> Int {
        let run = plan[0], walk = plan[1], reps = plan[2]
        guard reps > 0 else { return -1 }
        let s = Int(elapsed), cycle = run + walk
        if s >= reps * cycle - walk { return 2 * reps - 1 }
        return 2 * (s / cycle) + (s % cycle >= run ? 1 : 0)
    }

    private func checkCue() {
        let now = phase()
        guard state == .running, now != cue else { return }
        cue = now
        if now == 2 * plan[2] - 1 {
            announce("Aralıklar bitti. Eline sağlık.")
        } else if now % 2 == 1 {
            announce("Yürü. \(spoken(plan[1])).", low: true)
        } else {
            announce("Koş. \(spoken(plan[0])).")
        }
    }

    private func spoken(_ s: Int) -> String {
        var parts: [String] = []
        if s >= 60 { parts.append("\(s / 60) dakika") }
        if s % 60 > 0 { parts.append("\(s % 60) saniye") }
        return parts.joined(separator: " ")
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
        let from = meters, at = elapsed
        meters += step
        // Kilometrenin tam dolduğu anı iki konumun arasından bul
        while step > 0, meters >= 1000 * Double(laps.count + 1) {
            laps.append(lastAt + (at - lastAt) * (1000 * Double(laps.count + 1) - from) / step)
        }
        lastAt = at
        last = l
        segments[segments.count - 1].append([l.coordinate.latitude, l.coordinate.longitude])
        let n = Int(meters / 1000)
        if n > before {
            let pace = Int(elapsed / (meters / 1000))
            announce("\(n) kilometre. Tempo \(pace / 60) dakika \(pace % 60) saniye.")
        }
        if Date().timeIntervalSince(savedAt) > 10 { keep() }
        if Date().timeIntervalSince(shownAt) > 3 { showOnLockScreen() }
    }

    // MARK: Kilometre sesi ve anons

    /// Profil'deki "Uygulama sesleri" kapalıysa hiçbir şey çalmaz.
    func mute(_ on: Bool) {
        muted = on
        if on { voice.stopSpeaking(at: .immediate) }
    }

    private func announce(_ text: String, low: Bool = false) {
        guard !muted else { return }
        let audio = AVAudioSession.sharedInstance()
        // Müzik kapanmaz, anons süresince kısılır
        try? audio.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? audio.setActive(true)
        let sound = low ? lowDing : ding
        sound?.currentTime = 0
        sound?.play()
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "tr-TR")
        u.preUtteranceDelay = 0.7
        speaking += 1
        voice.speak(u)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { spoke() }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { spoke() }

    private func spoke() {
        speaking -= 1
        guard speaking <= 0 else { return } // sırada başka anons var
        speaking = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Ön izlemedeki iki notalı ses, WAV olarak.
    private static func dingSound(pitch: Double) -> Data {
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
            let v = (note(784 * pitch, t) + note(1175 * pitch, t - 0.14)) * tail * 0.4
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
