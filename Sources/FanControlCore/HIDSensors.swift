import Foundation
import IOKit

/// Temperature sensors exposed through the (private) IOHIDEventSystem API.
/// On Apple Silicon this is where the SSD ("NAND CH0 temp") and battery sensors live.
public final class HIDSensors {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias CopyEventFn = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias GetFloatFn = @convention(c) (AnyObject, Int32) -> Double

    private static let kIOHIDEventTypeTemperature: Int64 = 15
    private static let temperatureField: Int32 = 15 << 16

    private let copyProperty: CopyPropertyFn
    private let copyEvent: CopyEventFn
    private let getFloat: GetFloatFn
    private let services: [AnyObject]

    public init?() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let c = dlsym(h, "IOHIDEventSystemClientCreate"),
              let m = dlsym(h, "IOHIDEventSystemClientSetMatching"),
              let s = dlsym(h, "IOHIDEventSystemClientCopyServices"),
              let p = dlsym(h, "IOHIDServiceClientCopyProperty"),
              let e = dlsym(h, "IOHIDServiceClientCopyEvent"),
              let f = dlsym(h, "IOHIDEventGetFloatValue")
        else { return nil }
        copyProperty = unsafeBitCast(p, to: CopyPropertyFn.self)
        copyEvent = unsafeBitCast(e, to: CopyEventFn.self)
        getFloat = unsafeBitCast(f, to: GetFloatFn.self)

        guard let client = unsafeBitCast(c, to: CreateFn.self)(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
        let matching = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary
        _ = unsafeBitCast(m, to: SetMatchingFn.self)(client, matching)
        guard let arr = unsafeBitCast(s, to: CopyServicesFn.self)(client)?.takeRetainedValue() else { return nil }
        services = (arr as [AnyObject])
        _client = client
    }

    private let _client: AnyObject

    /// Current readings keyed by product name. Duplicate names are averaged.
    public func read() -> [String: Double] {
        var sums: [String: (Double, Int)] = [:]
        for svc in services {
            guard let name = copyProperty(svc, "Product" as CFString)?.takeRetainedValue() as? String,
                  let ev = copyEvent(svc, Self.kIOHIDEventTypeTemperature, 0, 0)?.takeRetainedValue()
            else { continue }
            let v = getFloat(ev, Self.temperatureField)
            guard v > 0, v < 150 else { continue }
            let cur = sums[name] ?? (0, 0)
            sums[name] = (cur.0 + v, cur.1 + 1)
        }
        return sums.mapValues { $0.0 / Double($0.1) }
    }
}
