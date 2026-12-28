#if canImport(Compression)
import Compression

extension CertificateNames {
    public static let brotli: Unpack = { packed, most in
        let size = 65_536
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { buffer.deallocate() }
        var stream = compression_stream(dst_ptr: buffer, dst_size: size, src_ptr: UnsafePointer(buffer), src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_BROTLI) == COMPRESSION_STATUS_OK else { throw Fault.damaged }
        defer { compression_stream_destroy(&stream) }
        return try packed.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { throw Fault.damaged }
            (stream.src_ptr, stream.src_size) = (base, source.count)
            var out: [UInt8] = []
            while true {
                (stream.dst_ptr, stream.dst_size) = (buffer, size)
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let made = size - stream.dst_size
                out += UnsafeBufferPointer(start: buffer, count: made)
                // Cut short, it reports no error but makes nothing more.
                guard out.count <= most, status == COMPRESSION_STATUS_END || status == COMPRESSION_STATUS_OK && made > 0 else { throw Fault.damaged }
                if status == COMPRESSION_STATUS_END { return out }
            }
        }
    }
}
#else
extension CertificateNames {
    /// Foundation has no Brotli on Linux, where only this package's tests run and bring their own.
    public static let brotli: Unpack = { _, _ in throw Fault.damaged }
}
#endif
