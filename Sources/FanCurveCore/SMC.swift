import CSMC
import Foundation

/// Four-character SMC codes ("F0Ac", "flt ") <-> UInt32.
public enum FourCC {
    public static func code(_ s: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in s.utf8.prefix(4) { result = (result << 8) | UInt32(byte) }
        return result
    }

    public static func string(_ code: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

public struct SMCError: Error, CustomStringConvertible {
    public let key: String
    public let code: Int32

    public init(key: String, code: Int32) {
        self.key = key
        self.code = code
    }

    public var description: String { "SMC \(key): error 0x\(String(UInt32(bitPattern: code), radix: 16))" }
}

/// One value read from the SMC, with decoding for the types used by fans and sensors.
public struct SMCReading {
    public let key: String
    public let type: String
    public let bytes: [UInt8]

    public init(key: String, type: String, bytes: [UInt8]) {
        self.key = key
        self.type = type
        self.bytes = bytes
    }

    public var number: Double? {
        switch type {
        case "flt ":
            guard bytes.count == 4 else { return nil }
            let raw = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            return Double(Float(bitPattern: raw))
        case "ui8 ", "flag":
            return bytes.first.map(Double.init)
        case "ui16":
            guard bytes.count == 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        case "ui32":
            guard bytes.count == 4 else { return nil }
            return Double(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
        case "fpe2":
            guard bytes.count == 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        case "sp78":
            guard bytes.count == 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        default:
            return nil
        }
    }
}

/// Thin wrapper over the AppleSMC user client.
public final class SMC: SMCAccess {
    private var conn: io_connect_t = 0

    public init() throws {
        let kr = smc_open(&conn)
        guard kr == KERN_SUCCESS else { throw SMCError(key: "open", code: kr) }
    }

    deinit { smc_close(conn) }

    public func read(_ key: String) throws -> SMCReading {
        var value = SMCValue()
        let kr = smc_read(conn, FourCC.code(key), &value)
        guard kr == KERN_SUCCESS else { throw SMCError(key: key, code: kr) }
        let bytes = withUnsafeBytes(of: value.bytes) { Array($0.prefix(Int(value.dataSize))) }
        return SMCReading(key: key, type: FourCC.string(value.dataType), bytes: bytes)
    }

    public func write(_ key: String, bytes: [UInt8]) throws {
        let kr = bytes.withUnsafeBufferPointer { smc_write(conn, FourCC.code(key), $0.baseAddress, UInt32($0.count)) }
        guard kr == KERN_SUCCESS else { throw SMCError(key: key, code: kr) }
    }

    /// Writes a number using the key's own data type.
    public func write(_ key: String, number: Double) throws {
        let type = try read(key).type
        let bytes: [UInt8]
        switch type {
        case "flt ":
            let raw = Float(number).bitPattern
            bytes = [UInt8(raw & 0xFF), UInt8(raw >> 8 & 0xFF), UInt8(raw >> 16 & 0xFF), UInt8(raw >> 24 & 0xFF)]
        case "ui8 ", "flag":
            bytes = [UInt8(clamping: Int(number))]
        case "ui16":
            let v = UInt16(clamping: Int(number))
            bytes = [UInt8(v >> 8), UInt8(v & 0xFF)]
        case "fpe2":
            let v = UInt16(clamping: Int(number * 4))
            bytes = [UInt8(v >> 8), UInt8(v & 0xFF)]
        default:
            throw SMCError(key: "\(key) (type \(type))", code: -1)
        }
        try write(key, bytes: bytes)
    }

    public func allKeys() -> [String] {
        let count = smc_key_count(conn)
        return (0..<count).compactMap { index in
            let code = smc_key_at_index(conn, index)
            return code == 0 ? nil : FourCC.string(code)
        }
    }
}
