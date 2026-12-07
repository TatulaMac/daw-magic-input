// Device profiles: what the app needs to know about a touch device that the device
// does not tell us. They are DATA (JSON files), so people with other devices can add
// or fix them without changing code: built-in ones in Sources/TouchInput/Profiles,
// user ones in the app's "Devices" folder (same format; a user file with the same id
// replaces the built-in one).
import Foundation

public struct DeviceProfile: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case trackpad, mouse, builtInTrackpad
    }

    /// Part of the surface a fingertip's centre can't reach, as a share of each side
    /// (e.g. the Magic Trackpad's rim stops the finger ≈ 10 mm from the edge).
    public struct Reach: Codable, Sendable, Equatable {
        public var left, right, bottom, top: Double
        public init(left: Double, right: Double, bottom: Double, top: Double) {
            self.left = left; self.right = right; self.bottom = bottom; self.top = top
        }
    }

    public var id: String
    /// Product name; the same in every language.
    public var name: String
    public var kind: Kind
    /// MultitouchSupport family IDs that are known (tested) to be this device.
    public var familyIDs: [Int]
    /// Built-in trackpads: Mac model identifiers this profile is for (e.g. "Mac16,1",
    /// `hw.model`), from users' shared calibrations. Optional in JSON.
    public var macModels: [String]?
    /// Touch surface in mm, used when the device is not connected (or doesn't report
    /// its size). When connected, the size the device reports wins.
    public var surfaceWidth: Double
    public var surfaceHeight: Double
    public var reach: Reach
    /// How hard a soft and a hard tap press in the first frame (velocity 1 … 127 between
    /// them). nil = the device reports no usable force (fixed velocity).
    public var force: ForceRange?

    public struct ForceRange: Codable, Sendable, Equatable {
        public var soft: Double
        public var hard: Double
        /// Aftertouch: force of a finger just resting (pressure 0) and of a firm press (127).
        /// Optional in JSON; defaults derived from `hard`.
        public var pressureStart: Double?
        public var pressureFull: Double?
        public var aftertouchStart: Double { pressureStart ?? hard / 4 }
        public var aftertouchFull: Double { pressureFull ?? hard * 4 }
        public init(soft: Double, hard: Double, pressureStart: Double? = nil, pressureFull: Double? = nil) {
            self.soft = soft; self.hard = hard; self.pressureStart = pressureStart; self.pressureFull = pressureFull
        }
    }
    /// Where the numbers come from; what is tested and what is a guess.
    public var notes: String?

    public init(id: String, name: String, kind: Kind, familyIDs: [Int], surfaceWidth: Double,
                surfaceHeight: Double, reach: Reach, force: ForceRange? = nil, notes: String? = nil) {
        self.force = force
        self.id = id; self.name = name; self.kind = kind; self.familyIDs = familyIDs
        self.surfaceWidth = surfaceWidth; self.surfaceHeight = surfaceHeight; self.reach = reach; self.notes = notes
    }

    public var aspectRatio: Double { surfaceHeight > 0 ? surfaceWidth / surfaceHeight : 1 }

    /// The profile that describes a connected device: for a built-in trackpad a profile
    /// made for this Mac model first, then a known family ID, then by kind (built-in →
    /// built-in trackpad; a surface taller than wide → mouse; otherwise a trackpad).
    public static func match(_ device: TouchDevice, in profiles: [DeviceProfile],
                             macModel: String = MacModel.identifier) -> DeviceProfile? {
        if device.isBuiltIn, let model = profiles.first(where: { $0.macModels?.contains(macModel) == true }) {
            return model
        }
        if let exact = profiles.first(where: { $0.familyIDs.contains(device.familyID) }) { return exact }
        let kind: Kind
        if device.isBuiltIn { kind = .builtInTrackpad }
        else if let s = device.sensorSize, s.aspectRatio < 1 { kind = .mouse }
        else { kind = .trackpad }
        return profiles.first { $0.kind == kind }
    }

    /// The profiles shipped with the app, then the user's files from `userDirectory`
    /// (a user profile with the same id replaces the shipped one). Unreadable user
    /// files are skipped.
    public static func load(userDirectory: URL? = nil) -> [DeviceProfile] {
        var result = bundled
        guard let dir = userDirectory,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return result
        }
        for url in files.filter({ $0.pathExtension.lowercased() == "json" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: url),
                  let profile = try? JSONDecoder().decode(DeviceProfile.self, from: data) else { continue }
            if let i = result.firstIndex(where: { $0.id == profile.id }) { result[i] = profile } else { result.append(profile) }
        }
        return result
    }

    /// Shipped profiles in menu order: Magic Trackpad, Magic Mouse, built-in trackpad.
    public static let bundled: [DeviceProfile] = {
        let order = ["magic-trackpad", "magic-mouse", "built-in-trackpad"]
        let urls = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Profiles") ?? []
        let profiles = urls.compactMap { try? JSONDecoder().decode(DeviceProfile.self, from: Data(contentsOf: $0)) }
        return profiles.sorted { (order.firstIndex(of: $0.id) ?? 99, $0.name) < (order.firstIndex(of: $1.id) ?? 99, $1.name) }
    }()
}

/// The Mac's model identifier, e.g. "Mac16,10" (public sysctl `hw.model`). Saved with a
/// calibration so a shared result can become the default for that MacBook model.
public enum MacModel {
    public static let identifier: String = {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return "unknown" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }()
}
