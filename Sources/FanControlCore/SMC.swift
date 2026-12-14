import Foundation
import IOKit

/// Low-level access to the AppleSMC kernel service.
/// Reading works as a normal user; writing (fan control) requires root.
public final class SMC {
    public enum SMCError: Error, CustomStringConvertible {
        case serviceNotFound
        case openFailed(kern_return_t)
        case callFailed(kern_return_t)
        case smcResult(UInt8, key: String)
        case keyNotFound(String)
        case unsupportedType(String)
        case badKey(String)

        public var description: String {
            switch self {
            case .serviceNotFound: return "AppleSMC service not found"
            case .openFailed(let r): return "IOServiceOpen failed: \(r)"
            case .callFailed(let r):
                if r == kIOReturnNotPrivileged { return "not privileged (run as root)" }
                return String(format: "IOConnectCallStructMethod failed: 0x%08x", r)
            case .smcResult(let c, let k): return "SMC returned error \(c) for key \(k)"
            case .keyNotFound(let k): return "SMC key not found: \(k)"
            case .unsupportedType(let t): return "unsupported SMC data type: \(t)"
            case .badKey(let k): return "invalid SMC key: \(k)"
            }
        }
    }

    // Matches the kernel's SMCParamStruct layout (80 bytes).
    struct KeyDataVer { var major: UInt8 = 0; var minor: UInt8 = 0; var build: UInt8 = 0; var reserved: UInt8 = 0; var release: UInt16 = 0 }
    struct PLimitData { var version: UInt16 = 0; var length: UInt16 = 0; var cpuPLimit: UInt32 = 0; var gpuPLimit: UInt32 = 0; var memPLimit: UInt32 = 0 }
    struct KeyInfo { var dataSize: UInt32 = 0; var dataType: UInt32 = 0; var dataAttributes: UInt8 = 0; var pad0: UInt8 = 0; var pad1: UInt8 = 0; var pad2: UInt8 = 0 }
    typealias Bytes32 = (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                         UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                         UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                         UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)
    struct Param {
        var key: UInt32 = 0
        var vers = KeyDataVer()
        var pLimitData = PLimitData()
        var keyInfo = KeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: Bytes32 = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                              0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    enum Selector: UInt8 { case readBytes = 5, writeBytes = 6, readIndex = 8, readKeyInfo = 9 }
    static let kernelIndex: UInt32 = 2

    public struct Value {
        public let key: String
        public let type: String
        public let bytes: [UInt8]

        /// Numeric interpretation of the value, if the type is known.
        public var double: Double? {
            switch type {
            case "flt ":
                guard bytes.count >= 4 else { return nil }
                let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
                return Double(Float(bitPattern: bits))
            case "ui8 ": return bytes.first.map(Double.init)
            case "ui16": return bytes.count >= 2 ? Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) : nil
            case "ui32":
                guard bytes.count >= 4 else { return nil }
                return Double(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
            case "sp78":
                guard bytes.count >= 2 else { return nil }
                return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
            case "fpe2":
                guard bytes.count >= 2 else { return nil }
                return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
            default: return nil
            }
        }
    }

    private var conn: io_connect_t = 0
    private var infoCache: [UInt32: KeyInfo] = [:]
    private let lock = NSLock()

    public init() throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { throw SMCError.serviceNotFound }
        defer { IOObjectRelease(service) }
        let r = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard r == kIOReturnSuccess else { throw SMCError.openFailed(r) }
    }

    deinit { IOServiceClose(conn) }

    static func fourCC(_ s: String) throws -> UInt32 {
        let u = Array(s.utf8)
        guard u.count == 4 else { throw SMCError.badKey(s) }
        return u.reduce(0) { $0 << 8 | UInt32($1) }
    }

    static func string(_ v: UInt32) -> String {
        String(bytes: [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)], encoding: .ascii) ?? "????"
    }

    private func call(_ input: inout Param) throws -> Param {
        var output = Param()
        var outSize = MemoryLayout<Param>.stride
        let r = IOConnectCallStructMethod(conn, Self.kernelIndex, &input, MemoryLayout<Param>.stride, &output, &outSize)
        guard r == kIOReturnSuccess else { throw SMCError.callFailed(r) }
        return output
    }

    private func keyInfo(_ key: UInt32) throws -> KeyInfo {
        if let i = infoCache[key] { return i }
        var p = Param()
        p.key = key
        p.data8 = Selector.readKeyInfo.rawValue
        let out = try call(&p)
        if out.result == 132 { throw SMCError.keyNotFound(Self.string(key)) }
        guard out.result == 0 else { throw SMCError.smcResult(out.result, key: Self.string(key)) }
        infoCache[key] = out.keyInfo
        return out.keyInfo
    }

    public func read(_ key: String) throws -> Value {
        lock.lock(); defer { lock.unlock() }
        let k = try Self.fourCC(key)
        let info = try keyInfo(k)
        var p = Param()
        p.key = k
        p.keyInfo.dataSize = info.dataSize
        p.data8 = Selector.readBytes.rawValue
        let out = try call(&p)
        guard out.result == 0 else { throw SMCError.smcResult(out.result, key: key) }
        let n = min(Int(info.dataSize), 32)
        let bytes = withUnsafeBytes(of: out.bytes) { Array($0.prefix(n)) }
        return Value(key: key, type: Self.string(info.dataType), bytes: bytes)
    }

    public func readDouble(_ key: String) -> Double? { (try? read(key))?.double }

    public func write(_ key: String, bytes: [UInt8]) throws {
        lock.lock(); defer { lock.unlock() }
        let k = try Self.fourCC(key)
        let info = try keyInfo(k)
        var p = Param()
        p.key = k
        p.keyInfo.dataSize = info.dataSize
        p.data8 = Selector.writeBytes.rawValue
        withUnsafeMutableBytes(of: &p.bytes) { buf in
            for (i, b) in bytes.prefix(min(Int(info.dataSize), 32)).enumerated() { buf[i] = b }
        }
        let out = try call(&p)
        guard out.result == 0 else { throw SMCError.smcResult(out.result, key: key) }
    }

    /// Write a numeric value, encoded according to the key's SMC data type.
    public func write(_ key: String, value: Double) throws {
        let type = try read(key).type
        let bytes: [UInt8]
        switch type {
        case "flt ":
            let b = Float(value).bitPattern
            bytes = [UInt8(b & 0xff), UInt8(b >> 8 & 0xff), UInt8(b >> 16 & 0xff), UInt8(b >> 24 & 0xff)]
        case "ui8 ": bytes = [UInt8(clamping: Int(value))]
        case "ui16": let v = UInt16(clamping: Int(value)); bytes = [UInt8(v >> 8), UInt8(v & 0xff)]
        case "fpe2": let v = UInt16(clamping: Int(value * 4)); bytes = [UInt8(v >> 8), UInt8(v & 0xff)]
        default: throw SMCError.unsupportedType(type)
        }
        try write(key, bytes: bytes)
    }

    public func keyCount() -> Int { Int(readDouble("#KEY") ?? 0) }

    public func key(at index: Int) throws -> String {
        lock.lock(); defer { lock.unlock() }
        var p = Param()
        p.data8 = Selector.readIndex.rawValue
        p.data32 = UInt32(index)
        let out = try call(&p)
        guard out.result == 0 else { throw SMCError.smcResult(out.result, key: "#\(index)") }
        return Self.string(out.key)
    }

    public func allKeys() -> [String] {
        (0..<keyCount()).compactMap { try? key(at: $0) }
    }
}

