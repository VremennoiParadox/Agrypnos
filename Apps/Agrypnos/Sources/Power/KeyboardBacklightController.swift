import Foundation
import IOKit

enum KeyboardBacklightController {
    private static let keys = [
        "KeyboardBacklightBrightness",
        "KeyboardBacklightUserBrightness",
        "KeyboardBacklight",
    ]

    static func setOff() {
        setBrightness(0)
    }

    static func current() -> Double? {
        for name in serviceNames {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching(name))
            guard service != 0 else { continue }
            defer { IOObjectRelease(service) }
            if let value = read(from: service) { return value }
        }
        return CoreBrightnessKeyboard.level()
    }

    static func setBrightness(_ value: Double) {
        for name in serviceNames {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching(name))
            guard service != 0 else { continue }
            write(value, to: service)
            IOObjectRelease(service)
        }
        CoreBrightnessKeyboard.set(value)
    }

    private static let serviceNames = [
        "AppleHIDKeyboardEventDriverV2",
        "AppleHIDKeyboardEventDriver",
        "AppleKeyboard",
    ]

    static func read(from service: io_object_t) -> Double? {
        for key in keys {
            guard let unmanaged = IORegistryEntryCreateCFProperty(
                service,
                key as CFString,
                kCFAllocatorDefault,
                0
            ) else { continue }
            let value = unmanaged.takeRetainedValue()
            if let number = value as? NSNumber { return number.doubleValue }
        }
        return nil
    }

    static func write(_ value: Double, to service: io_object_t) {
        let number = NSNumber(value: value)
        for key in keys {
            IORegistryEntrySetCFProperty(service, key as CFString, number)
        }
    }
}

/// Apple-silicon MacBooks (seen on Mac16,12) have none of the IORegistry keys above; their backlight
/// goes through CoreBrightness's KeyboardBrightnessClient. Private API, so every call checks it exists.
private enum CoreBrightnessKeyboard {
    nonisolated(unsafe) private static let client: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        return type.init()
    }()
    private static let idsSelector = NSSelectorFromString("copyKeyboardBacklightIDs")
    private static let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    private static let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

    private static func keyboardID() -> UInt64? {
        guard let client, client.responds(to: idsSelector),
              let ids = client.perform(idsSelector)?.takeRetainedValue() as? [NSNumber] else { return nil }
        return ids.first?.uint64Value
    }

    static func level() -> Double? {
        guard let client, client.responds(to: getSelector), let id = keyboardID(),
              let imp = class_getMethodImplementation(type(of: client), getSelector) else { return nil }
        typealias Get = @convention(c) (AnyObject, Selector, UInt64) -> Float
        return Double(unsafeBitCast(imp, to: Get.self)(client, getSelector, id))
    }

    static func set(_ value: Double) {
        guard let client, client.responds(to: setSelector), let id = keyboardID(),
              let imp = class_getMethodImplementation(type(of: client), setSelector) else { return }
        typealias Set = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
        _ = unsafeBitCast(imp, to: Set.self)(client, setSelector, Float(value), id)
    }
}
