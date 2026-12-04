import Foundation
#if canImport(Compression)
import Compression
#endif

/// Decompressione a flusso dei file .gz (le guide XMLTV indicate dalle liste M3U
/// sono spesso "guide.xml.gz"). Lavora a blocchi: niente file interi in memoria.
public enum GzipFile {

    /// Vero se il file comincia con la firma gzip (1F 8B).
    public static func isGzip(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        let d = [UInt8](h.readData(ofLength: 2))
        return d.count == 2 && d[0] == 0x1F && d[1] == 0x8B
    }

    /// Decomprime `src` (gzip) in `dst`. Restituisce false se il file non è gzip o è rovinato.
    public static func decompress(_ src: URL, to dst: URL) -> Bool {
        #if canImport(Compression)
        guard let input = try? FileHandle(forReadingFrom: src) else { return false }
        defer { try? input.close() }
        let fm = FileManager.default
        try? fm.removeItem(at: dst)
        guard fm.createFile(atPath: dst.path, contents: nil),
              let output = try? FileHandle(forWritingTo: dst) else { return false }
        defer { try? output.close() }

        let chunk = 1 << 20
        let first = input.readData(ofLength: chunk)
        guard let headerLen = headerLength(first) else { return false }
        // COMPRESSION_ZLIB è DEFLATE "nudo": si salta l'intestazione gzip.
        var pending = Data(first.dropFirst(headerLen))

        let dstBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { dstBuf.deallocate() }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            return false
        }
        defer { compression_stream_destroy(stream) }

        var wrote = false
        while true {
            if pending.isEmpty { pending = input.readData(ofLength: chunk) }
            let isLast = pending.isEmpty
            let flags = isLast ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            var status = COMPRESSION_STATUS_OK
            var consumed = 0
            pending.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let src = raw.bindMemory(to: UInt8.self)
                stream.pointee.src_ptr = src.baseAddress ?? UnsafePointer(dstBuf)
                stream.pointee.src_size = src.count
                repeat {
                    stream.pointee.dst_ptr = dstBuf
                    stream.pointee.dst_size = chunk
                    status = compression_stream_process(stream, flags)
                    let produced = chunk - stream.pointee.dst_size
                    if produced > 0 {
                        output.write(Data(bytes: dstBuf, count: produced))
                        wrote = true
                    }
                } while status == COMPRESSION_STATUS_OK
                    && (stream.pointee.src_size > 0 || stream.pointee.dst_size == 0)
                consumed = src.count - stream.pointee.src_size
            }
            if status == COMPRESSION_STATUS_ERROR { return false }
            if status == COMPRESSION_STATUS_END { return true }
            if isLast { return wrote }   // file troncato: tiene quello che c'è
            pending = consumed >= pending.count ? Data() : Data(pending.dropFirst(consumed))
        }
        #else
        return false
        #endif
    }

    /// Lunghezza dell'intestazione gzip (RFC 1952), nil se non è un gzip DEFLATE.
    static func headerLength(_ d: Data) -> Int? {
        let b = [UInt8](d.prefix(65_536))
        guard b.count >= 10, b[0] == 0x1F, b[1] == 0x8B, b[2] == 8 else { return nil }
        let flags = b[3]
        var i = 10
        if flags & 0x04 != 0 {                         // FEXTRA
            guard i + 2 <= b.count else { return nil }
            i += 2 + (Int(b[i]) | (Int(b[i + 1]) << 8))
        }
        if flags & 0x08 != 0 {                         // FNAME
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 0x10 != 0 {                         // FCOMMENT
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 0x02 != 0 { i += 2 }                // FHCRC
        return i <= b.count ? i : nil
    }
}
