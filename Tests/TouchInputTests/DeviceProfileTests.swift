import Foundation
import Testing
import TouchInput

@Suite struct DeviceProfileTests {
    @Test func shippedProfilesLoadInOrder() {
        #expect(DeviceProfile.bundled.map(\.id) == ["magic-trackpad", "magic-mouse", "built-in-trackpad"])
        let trackpad = DeviceProfile.bundled[0]
        #expect(abs(trackpad.aspectRatio - 156.0 / 110.4) < 1e-9)
        #expect(DeviceProfile.bundled[1].aspectRatio < 1)          // Magic Mouse: tall and narrow
    }

    @Test func matching() {
        let p = DeviceProfile.bundled
        // The owner's Magic Trackpad (USB-C, 2024): family 129, external.
        #expect(DeviceProfile.match(TouchDevice(id: 1, isBuiltIn: false, familyID: 129,
                                                sensorSize: SensorSize(width: 156, height: 110.4)), in: p)?.id == "magic-trackpad")
        #expect(DeviceProfile.match(TouchDevice(id: 2, isBuiltIn: true, familyID: 999, sensorSize: nil), in: p)?.id
                == "built-in-trackpad")
        #expect(DeviceProfile.match(TouchDevice(id: 3, isBuiltIn: false, familyID: 999,
                                                sensorSize: SensorSize(width: 50, height: 90)), in: p)?.id == "magic-mouse")
        #expect(DeviceProfile.match(TouchDevice(id: 4, isBuiltIn: false, familyID: 999,
                                                sensorSize: SensorSize(width: 150, height: 100)), in: p)?.id == "magic-trackpad")
    }

    @Test func macModelProfileWinsForBuiltIn() {
        var model = DeviceProfile.bundled[2]
        model.id = "macbook-test"; model.macModels = ["Mac99,1"]
        let p = DeviceProfile.bundled + [model]
        let builtIn = TouchDevice(id: 2, isBuiltIn: true, familyID: 999, sensorSize: nil)
        #expect(DeviceProfile.match(builtIn, in: p, macModel: "Mac99,1")?.id == "macbook-test")
        #expect(DeviceProfile.match(builtIn, in: p, macModel: "Mac1,1")?.id == "built-in-trackpad")
        #expect(!MacModel.identifier.isEmpty)
    }

    @Test func userProfileReplacesOrAdds() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dmi-dev-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var fixed = DeviceProfile.bundled[1]
        fixed.surfaceWidth = 50
        var custom = DeviceProfile.bundled[0]
        custom.id = "my-pad"; custom.name = "My Pad"; custom.familyIDs = [777]
        try JSONEncoder().encode(fixed).write(to: dir.appendingPathComponent("mouse.json"))
        try JSONEncoder().encode(custom).write(to: dir.appendingPathComponent("mine.json"))
        try Data("nope".utf8).write(to: dir.appendingPathComponent("broken.json"))
        let all = DeviceProfile.load(userDirectory: dir)
        #expect(all.map(\.id) == ["magic-trackpad", "magic-mouse", "built-in-trackpad", "my-pad"])
        #expect(all[1].surfaceWidth == 50)
    }
}
