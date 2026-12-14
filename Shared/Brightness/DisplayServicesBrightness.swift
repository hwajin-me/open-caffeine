import ColorSync
import CoreGraphics
import Foundation
import os.log

/// Hardware brightness through the private DisplayServices framework, as used by
/// Control Center and the brightness keys: built-in displays and external ones that
/// speak Apple's protocol (Apple's own, LG UltraFine). It is looked up at run time, so
/// if Apple ever removes it no display is controllable and only the black cover is left.
///
/// Other monitors would need DDC/CI. That is left out on purpose: levels can't be read
/// back reliably, and a monitor stuck at black has no brightness keys to rescue it.
struct DisplayServicesBrightness: BrightnessControlling {
    private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias GetLevel = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetLevel = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let log = Logger(subsystem: "com.opencaffeine", category: "dimming")
    private static let framework = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY
    )
    private static let canChange = function("DisplayServicesCanChangeBrightness", as: CanChange.self)
    private static let getLevel = function("DisplayServicesGetBrightness", as: GetLevel.self)
    private static let setLevel = function("DisplayServicesSetBrightness", as: SetLevel.self)

    private static func function<Function>(_ name: String, as type: Function.Type) -> Function? {
        framework.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }

    func displays() -> [ControllableDisplay] {
        guard let canChange = Self.canChange else { return [] }
        var numbers = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(numbers.count), &numbers, &count) == .success else { return [] }
        return numbers.prefix(Int(count)).compactMap { number in
            guard CGDisplayIsAsleep(number) == 0, canChange(number),
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
                  let id = CFUUIDCreateString(nil, uuid) as String? else { return nil }
            let hardware = [
                CGDisplayVendorNumber(number), CGDisplayModelNumber(number), CGDisplaySerialNumber(number),
            ]
            return ControllableDisplay(
                id: id, hardware: hardware.map(String.init).joined(separator: "-"), number: number
            )
        }
    }

    func brightness(of display: ControllableDisplay) -> Float? {
        var level: Float = 0
        guard let getLevel = Self.getLevel, getLevel(display.number, &level) == 0, level.isFinite else { return nil }
        return level
    }

    func setBrightness(_ level: Float, of display: ControllableDisplay) {
        let result = Self.setLevel?(display.number, level) ?? -1
        if result != 0 { Self.log.error("Setting the brightness failed: \(result)") }
    }
}
