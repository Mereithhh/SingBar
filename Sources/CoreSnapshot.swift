import Foundation

// Recognize the compact /connections response emitted by the bundled core.
// Any difference in shape, escaping or number format defers the entire sample
// to JSONDecoder. No previous frame or controller buffer is kept here.
struct CoreSnapshot {
    let rows:[Connection]
    let totals:Transfer

    static func decode(_ data:Data,directTags:Set<String>?) -> Self? {
        data.withUnsafeBytes { bytes in
            var reader = Reader(bytes:bytes.bindMemory(to:UInt8.self))
            return reader.read(directTags:directTags)
        }
    }

    private struct Reader {
        let bytes:UnsafeBufferPointer<UInt8>
        var offset = 0

        @inline(__always) mutating func eat(_ literal:StaticString) -> Bool {
            let length = literal.utf8CodeUnitCount
            guard length <= bytes.count - offset, let base = bytes.baseAddress,
                  memcmp(base + offset,literal.utf8Start,length) == 0 else { return false }
            offset += length
            return true
        }

        // Only short, nonnegative integers exactly representable as Double.
        mutating func counter() -> Double? {
            if eat("0") { return 0 }
            let start = offset
            var value = 0
            while offset < bytes.count {
                let digit = bytes[offset] &- 48
                if digit > 9 { break }
                guard offset - start < 15 else { return nil }
                value = value * 10 + Int(digit)
                offset += 1
            }
            return offset == start ? nil : Double(value)
        }

        mutating func string() -> String? {
            guard eat("\"") else { return nil }
            var start = offset
            var prefix = ""
            var high:UInt8 = 0
            while offset < bytes.count {
                let c = bytes[offset]
                guard c >= 32 else { return nil }
                if c == 34 || c == 92 {
                    let slice = bytes[start..<offset]
                    let part:String
                    if high < 128 { part = String(decoding:slice,as:UTF8.self) }
                    else if let valid = String(bytes:slice,encoding:.utf8) { part = valid }
                    else { return nil }
                    if c == 34 {
                        offset += 1
                        return prefix.isEmpty ? part : prefix + part
                    }
                    // The core HTML-escapes the arrow in "rule => action".
                    guard eat("\\u003e") else { return nil }
                    prefix += part
                    prefix.append(">")
                    start = offset
                    high = 0
                } else { high |= c; offset += 1 }
            }
            return nil
        }

        // Source endpoints are used only in the separate attribution pass.
        mutating func skipASCII() -> Bool {
            guard eat("\"") else { return false }
            while offset < bytes.count {
                let c = bytes[offset]
                offset += 1
                if c == 34 { return true }
                if c < 32 || c >= 128 || c == 92 { return false }
            }
            return false
        }

        mutating func item() -> ConnectionSnapshot.Row? {
            guard eat(#"{"chains":["#) else { return nil }
            var chain = [String]()
            if !eat("]") {
                repeat {
                    guard let tag = string() else { return nil }
                    chain.append(tag)
                } while eat(",")
                guard eat("]") else { return nil }
            }
            guard eat(#","download":"#), let down = counter(),
                  eat(#","id":"#), let id = string(),
                  eat(#","metadata":{"destinationIP":"#), let ip = string(),
                  eat(#","destinationPort":"#), let port = string(),
                  eat(#","dnsMode":"normal","host":"#), let host = string(),
                  eat(#","network":"#), let network = string(),
                  eat(#","processPath":"#), let process = string(),
                  eat(#","sourceIP":"#), skipASCII(),
                  eat(#","sourcePort":"#), skipASCII(),
                  eat(#","type":"#), let inbound = string(),
                  eat(#"},"rule":"#), let rule = string(),
                  eat(#","rulePayload":"","start":"#), let start = string(),
                  eat(#","upload":"#), let up = counter(), eat("}") else { return nil }
            let meta = ConnectionSnapshot.Meta(destinationIP:ip,host:host,processPath:process,process:nil,
                                               network:network,type:inbound,destinationPort:.init(value:port))
            return .init(id:id,rule:rule,rulePayload:"",start:start,chains:chain,metadata:meta,download:down,upload:up)
        }

        mutating func read(directTags:Set<String>?) -> CoreSnapshot? {
            guard eat(#"{"connections":["#) else { return nil }
            var rows = [Connection]()
            if !eat("]") {
                // Two objects per row. Braces in string values can only
                // overestimate this allocation hint. Never use it as a bound.
                var objects = 0
                for byte in bytes where byte == 123 { objects &+= 1 }
                rows.reserveCapacity(min(objects / 2,bytes.count / 256))
                repeat {
                    guard let value = item() else { return nil }
                    if let row = Connection(value,directTags:directTags) { rows.append(row) }
                } while eat(",")
                guard eat("]") else { return nil }
            }
            guard eat(#","downloadTotal":"#), let down = counter(),
                  eat(#","memory":"#), counter() != nil,
                  eat(#","uploadTotal":"#), let up = counter(), eat("}") else { return nil }
            _ = eat("\n")
            guard offset == bytes.count else { return nil }
            return CoreSnapshot(rows:rows,totals:.init(down:down,up:up))
        }
    }
}
