// Saved calibration results, one JSON file per device type in
// ~/Library/Application Support/<app>/Calibrations. The file is also what users share
// (owner, 2026-12-06): it holds the Mac model / device family, the resulting values and
// the raw measurements, so a result can be checked and then shipped as the default
// profile for that model. No personal data in it.
import Engine
import Foundation
import TouchInput

struct CalibrationRecord: Codable, Equatable {
    struct Device: Codable, Equatable {
        var profileName: String
        var builtIn: Bool
        var familyID: Int
        /// `hw.model`, e.g. "Mac16,1"; decides which MacBook a built-in result is for.
        var macModel: String
        var sensorWidth: Double?
        var sensorHeight: Double?
    }

    var format = "daw-magic-input-calibration"
    var version = 1
    var date: Date
    var appVersion: String
    var device: Device
    /// Velocity and aftertouch range. (Files from the first test builds also hold a
    /// "reach" from the removed edge step; it is ignored.)
    var force: DeviceProfile.ForceRange
    var samples: CalibrationSamples
}

enum CalibrationStore {
    @MainActor static var directory: URL { AppModel.supportDirectory.appending(path: "Calibrations") }

    /// Which calibration belongs to a device: built-in trackpads per Mac model (models
    /// differ), external devices per family (all Magic Trackpads of one kind alike).
    static func key(for device: TouchDevice) -> String {
        device.isBuiltIn ? "built-in-\(MacModel.identifier)" : "family-\(device.familyID)"
    }

    @MainActor static func url(forKey key: String) -> URL {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return directory.appending(path: String(safe) + ".json")
    }

    @MainActor static func load(key: String) -> CalibrationRecord? {
        guard let data = try? Data(contentsOf: url(forKey: key)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CalibrationRecord.self, from: data)
    }

    @MainActor static func save(_ record: CalibrationRecord, key: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: url(forKey: key), options: .atomic)
    }
}

/// The instruction shown in the overlay during a calibration run (localized).
func calibrationText(_ p: CalibrationProgress) -> String {
    let title: String
    let body: String
    switch p.step {
    case .softTaps:
        title = L("calibration.soft.title"); body = L("calibration.soft.body")
    case .hardTaps:
        title = L("calibration.hard.title"); body = L("calibration.hard.body")
    case .resting:
        title = L("calibration.resting.title"); body = L("calibration.resting.body")
    case .pressing:
        title = L("calibration.pressing.title"); body = L("calibration.pressing.body")
    }
    let head = L("calibration.step \(p.stepNumber) \(p.stepCount) \(title)")
    let count: String
    if p.waitingForLift {
        count = L("calibration.lift")
    } else if let start = p.startsAt, ProcessInfo.processInfo.systemUptime < start {   // same clock as the touches
        count = L("calibration.starting")
    } else {
        count = L("calibration.count \(p.done) \(p.step.target)")
    }
    return "\(head)\n\(body)\n\(count)\n\(L("calibration.escape"))"
}

/// Why a run failed, said to the user (localized).
func calibrationProblemText(_ problem: CalibrationProblem) -> String {
    switch problem {
    case .tapsTooSimilar: L("calibration.problem.taps")
    case .pressTooWeak: L("calibration.problem.press")
    case .noForce: L("calibration.noForce")
    }
}
