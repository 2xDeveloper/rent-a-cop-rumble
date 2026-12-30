import Foundation
import simd

// Little-endian binary writer/reader for the network codec.

struct ByteWriter {
    var data = Data()
    init(capacity: Int = 512) { data.reserveCapacity(capacity) }
    mutating func u8(_ v: UInt8) { data.append(v) }
    mutating func i8(_ v: Int8) { data.append(UInt8(bitPattern: v)) }
    mutating func bool(_ v: Bool) { data.append(v ? 1 : 0) }
    mutating func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
    mutating func i16(_ v: Int16) { u16(UInt16(bitPattern: v)) }
    mutating func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
    mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }
    mutating func u64(_ v: UInt64) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
    mutating func f32(_ v: Float) { u32(v.bitPattern) }
    mutating func f64(_ v: Double) { u64(v.bitPattern) }
    mutating func v2(_ v: V2) { f32(v.x); f32(v.y) }
    mutating func v3(_ v: V3) { f32(v.x); f32(v.y); f32(v.z) }
    mutating func str(_ s: String) {
        let b = Array(s.utf8.prefix(255))
        u8(UInt8(b.count)); data.append(contentsOf: b)
    }
    mutating func bytes(_ d: Data) { u32(UInt32(d.count)); data.append(d) }
}

struct ByteReader {
    let data: Data
    var i: Int
    var ok = true
    init(_ d: Data) { data = d; i = d.startIndex }
    private mutating func take(_ n: Int) -> Data? {
        guard ok, i + n <= data.endIndex else { ok = false; return nil }
        let d = data[i..<(i + n)]
        i += n
        return d
    }
    mutating func u8() -> UInt8 { take(1)?.first ?? 0 }
    mutating func i8() -> Int8 { Int8(bitPattern: u8()) }
    mutating func bool() -> Bool { u8() != 0 }
    mutating func u16() -> UInt16 {
        guard let d = take(2) else { return 0 }
        return d.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(as: UInt16.self)) }
    }
    mutating func i16() -> Int16 { Int16(bitPattern: u16()) }
    mutating func u32() -> UInt32 {
        guard let d = take(4) else { return 0 }
        return d.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
    }
    mutating func i32() -> Int32 { Int32(bitPattern: u32()) }
    mutating func u64() -> UInt64 {
        guard let d = take(8) else { return 0 }
        return d.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
    }
    mutating func f32() -> Float { Float(bitPattern: u32()) }
    mutating func f64() -> Double { Double(bitPattern: u64()) }
    mutating func v2() -> V2 { V2(f32(), f32()) }
    mutating func v3() -> V3 { V3(f32(), f32(), f32()) }
    mutating func str() -> String {
        let n = Int(u8())
        guard let d = take(n) else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
    mutating func bytes() -> Data { let n = Int(u32()); return take(n) ?? Data() }
}
