import CoreMotion
import Foundation

/// Reads the motion sensors of the iPhone while a run is skied, and keeps the turns and the jumps
/// that `MotionDetector` finds in what they say. What is found is also written to a file as it
/// comes, next to the points of the day under way: it is there again if the app is started again
/// before the day is saved.
///
/// The sensors are read thirty times a second, and only while a run may be going on (see
/// `Recorder.steerMotion`): on the lifts and standing they rest, for the battery.
final class MotionTracker {
    /// Count the turns and the jumps. On unless set off.
    static var isOn: Bool { UserDefaults.standard.object(forKey: Prefs.motion) as? Bool ?? true }
    /// Keep the readings themselves too, to tune the counting. Off unless set on.
    static var keepsReadings: Bool { UserDefaults.standard.bool(forKey: Prefs.motionLog) }
    /// Whether this iPhone has the sensors.
    static var available: Bool { sensors.isDeviceMotionAvailable }
    /// Readings a second.
    static let rate = 30.0

    /// One for the whole app, as Apple asks.
    private static let sensors = CMMotionManager()

    private let file: URL
    private let queue = OperationQueue()
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    // Used on the queue only.
    private var detector = MotionDetector()
    private var handle: FileHandle?
    private var readings: MotionReadings?
    // Under the lock.
    private var found = MotionLog()
    private var speed = -1.0
    /// On the main thread, as the recorder is.
    private var running = false

    /// `directory`: where the day under way is kept.
    init(directory: URL) {
        file = directory.appendingPathComponent("movimenti.jsonl")
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        found = Self.read(file)
    }

    /// What a file holds: a piece of the log on every line.
    static func read(_ file: URL) -> MotionLog {
        var out = MotionLog()
        guard let data = try? Data(contentsOf: file), !data.isEmpty else { return out }
        let decoder = JSONDecoder()
        for line in data.split(separator: 0x0A) {
            guard let piece = try? decoder.decode(MotionLog.self, from: Data(line)) else { continue }
            out.turns.append(contentsOf: piece.turns)
            out.jumps.append(contentsOf: piece.jumps)
        }
        return out
    }

    /// A new day: nothing counted yet.
    func begin() {
        clear()
    }

    /// The speed the GPS says now, for the readings that come.
    func follow(speed: Double) {
        lock.lock()
        self.speed = speed
        lock.unlock()
    }

    /// A run may be going on: the sensors are read.
    func wake() {
        guard !running, Self.isOn, Self.sensors.isDeviceMotionAvailable else { return }
        running = true
        // The sensors count the seconds from when the iPhone was switched on.
        let offset = Date().timeIntervalSinceReferenceDate - ProcessInfo.processInfo.systemUptime
        let keeps = Self.keepsReadings
        queue.addOperation { [weak self] in
            self?.readings = keeps ? MotionReadings() : nil
        }
        Self.sensors.deviceMotionUpdateInterval = 1 / Self.rate
        Self.sensors.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let g = motion.gravity, a = motion.userAcceleration, r = motion.rotationRate
            // What the iPhone feels is its weight and what moves it. It goes round the vertical,
            // which is where the weight points to, the other way up.
            self.take(MotionSample(t: motion.timestamp + offset, fx: g.x + a.x, fy: g.y + a.y, fz: g.z + a.z,
                                   spin: -(r.x * g.x + r.y * g.y + r.z * g.z), speed: self.speedNow))
        }
    }

    /// No run now, or the day is paused: the sensors rest, and what was going on is over.
    func rest() {
        guard running else { return }
        running = false
        Self.sensors.stopDeviceMotionUpdates()
        queue.addOperation { [weak self] in
            guard let self else { return }
            self.detector.finish()
            self.keep()
            self.readings?.close()
            self.readings = nil
        }
    }

    /// Everything counted so far.
    var all: MotionLog {
        queue.waitUntilAllOperationsAreFinished()
        lock.lock()
        defer { lock.unlock() }
        return found
    }

    /// The day was saved, or thrown away: nothing of it stays here.
    func forget() {
        rest()
        clear()
    }

    /// For the tests: readings as if the sensors gave them.
    func feed(_ samples: [MotionSample]) {
        queue.addOperation { [weak self] in
            guard let self else { return }
            for sample in samples { self.take(sample) }
            self.detector.finish()
            self.keep()
        }
    }

    private var speedNow: Double {
        lock.lock()
        defer { lock.unlock() }
        return speed
    }

    /// In its turn on the queue, after what was still to be written.
    private func clear() {
        queue.addOperation { [weak self] in
            guard let self else { return }
            self.detector = MotionDetector()
            self.lock.lock()
            self.found = MotionLog()
            self.lock.unlock()
            try? self.handle?.close()
            self.handle = nil
            try? FileManager.default.removeItem(at: self.file)
        }
    }

    /// A reading, on the queue.
    private func take(_ sample: MotionSample) {
        detector.add(sample)
        readings?.add(sample)
        keep()
    }

    /// What the detector found goes with the rest, and into the file.
    private func keep() {
        guard !detector.turns.isEmpty || !detector.jumps.isEmpty else { return }
        let new = detector.drain()
        lock.lock()
        found.turns.append(contentsOf: new.turns)
        found.jumps.append(contentsOf: new.jumps)
        lock.unlock()
        guard var data = try? encoder.encode(new) else { return }
        data.append(0x0A)
        if handle == nil {
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: nil)
            }
            handle = try? FileHandle(forWritingTo: file)
            _ = try? handle?.seekToEnd()
        }
        try? handle?.write(contentsOf: data)
    }
}

/// The readings themselves in a file, for who wants the counting tuned on their own skiing:
/// Documents/Sensori, one file a day, seen in the Files app. Thirty lines a second: about five
/// megabytes for an hour of runs.
final class MotionReadings {
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Sensori", isDirectory: true)
    }

    /// The files kept.
    static var files: [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return all.filter { $0.pathExtension == "csv" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// How many bytes they take.
    static var size: Int {
        files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    static func erase() {
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    private var handle: FileHandle?
    private var lines = ""
    private var waiting = 0

    init() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let name = DateFormatter()
        name.locale = Locale(identifier: "en_US_POSIX")
        name.dateFormat = "yyyy-MM-dd"
        let file = Self.folder.appendingPathComponent("sensori-\(name.string(from: Date())).csv")
        if !fm.fileExists(atPath: file.path) {
            fm.createFile(atPath: file.path, contents: Data("t,fx,fy,fz,spin,speed\n".utf8))
        }
        handle = try? FileHandle(forWritingTo: file)
        _ = try? handle?.seekToEnd()
    }

    func add(_ s: MotionSample) {
        lines += String(format: "%.3f,%.3f,%.3f,%.3f,%.3f,%.1f\n", s.t, s.fx, s.fy, s.fz, s.spin, s.speed)
        waiting += 1
        if waiting >= 60 { flush() }
    }

    func close() {
        flush()
        try? handle?.close()
        handle = nil
    }

    private func flush() {
        guard !lines.isEmpty else { return }
        try? handle?.write(contentsOf: Data(lines.utf8))
        lines = ""
        waiting = 0
    }
}
