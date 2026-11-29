import Darwin
import Foundation

/// Private Unix-domain IPC only. MCP clients see newline-delimited stdio; the
/// app link uses bounded length frames to avoid ambiguity with card text.
enum LocalWire {
    static let maxRequest = 512 * 1024, maxReply = 4 * 1024 * 1024
    static var directory: URL {
        // confstr, not TMPDIR: GUI and terminal clients must agree even when
        // the terminal is sandboxed or has overridden its temp directory.
        var buf = [CChar](repeating:0, count:Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, buf.count)
        let temp = n > 1 && n <= buf.count ? String(decoding:buf.prefix(n-1).map(UInt8.init(bitPattern:)),as:UTF8.self) : NSTemporaryDirectory()
        return URL(fileURLWithPath:temp).appendingPathComponent("lingovault-mcp-v1",isDirectory:true)
    }
    static func secure(_ dir: URL, create: Bool) throws {
        if create && mkdir(dir.path,0o700) != 0 && errno != EEXIST { throw MCPFailure("Cannot create the private app bridge directory.") }
        var st = stat()
        guard lstat(dir.path,&st) == 0, st.st_uid == geteuid(), (st.st_mode & S_IFMT) == S_IFDIR, st.st_mode & 0o077 == 0
        else { throw MCPFailure("Private app bridge directory missing or not owned by this user (0700).") }
    }
    static func address<T>(_ dir: URL, _ action: (UnsafePointer<sockaddr>,socklen_t)->T) throws -> T {
        var a = sockaddr_un(); let bytes = Array(dir.appendingPathComponent("app.sock").path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue:a.sun_path) else { throw MCPFailure("Bridge socket path is too long.") }
        a.sun_family = sa_family_t(AF_UNIX); a.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of:&a.sun_path) { dst in bytes.withUnsafeBytes { dst.copyMemory(from:$0) } }
        return withUnsafePointer(to:&a) { ptr in ptr.withMemoryRebound(to:sockaddr.self, capacity:1) { action($0,socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }
    static func socketFD() throws -> Int32 {
        let fd = socket(AF_UNIX,SOCK_STREAM,0); guard fd >= 0 else { throw MCPFailure("Socket creation failed.") }
        configure(fd); return fd
    }
    static func configure(_ fd: Int32) {
        _ = fcntl(fd,F_SETFD,FD_CLOEXEC)
        var one:Int32=1; setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,socklen_t(MemoryLayout.size(ofValue:one)))
        var tv = timeval(tv_sec:12,tv_usec:0)
        for opt in [SO_SNDTIMEO,SO_RCVTIMEO] { setsockopt(fd,SOL_SOCKET,opt,&tv,socklen_t(MemoryLayout.size(ofValue:tv))) }
    }
    static func sameUser(_ fd: Int32) -> Bool {
        var uid = uid_t.max, gid = gid_t.max; return getpeereid(fd,&uid,&gid) == 0 && uid == geteuid()
    }
    static func connectTo(_ dir: URL) throws -> Int32 {
        try secure(dir, create:false)
        let fd = try socketFD()
        do {
            guard try address(dir, { Darwin.connect(fd,$0,$1) }) == 0, sameUser(fd) else { throw MCPFailure("App bridge unavailable.") }
            return fd
        } catch { close(fd); throw error }
    }
    static func send(_ data: Data, to fd: Int32, limit: Int) throws {
        guard data.count <= limit else { throw MCPFailure("Message too large.") }
        var n = UInt32(data.count).bigEndian
        var frame = Data(bytes:&n,count:4); frame.append(data)
        try frame.withUnsafeBytes { buf in
            var offset=0
            while offset<buf.count {
                let n = Darwin.write(fd,buf.baseAddress!+offset,buf.count-offset)
                if n<0 && errno == EINTR { continue }
                guard n>0 else { throw MCPFailure("Connection closed during write.") }; offset += n
            }
        }
    }
    static func receive(from fd:Int32, limit:Int) throws -> Data {
        func bytes(_ n:Int) throws -> Data {
            var data=Data(count:n)
            try data.withUnsafeMutableBytes { buf in
                var i=0; while i<n {
                    let r=Darwin.read(fd,buf.baseAddress!+i,n-i)
                    if r<0 && errno == EINTR { continue }
                    guard r>0 else { throw MCPFailure("Connection closed or timed out.") }; i += r
                }
            }; return data
        }
        let n = try bytes(4).reduce(0) { ($0 << 8) | Int($1) }
        guard (1...limit).contains(n) else { throw MCPFailure("Invalid frame size.") }
        return try bytes(n)
    }
}
