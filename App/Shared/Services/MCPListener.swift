import Darwin
import Foundation

/// Serial accept queue + bounded workers. The main actor is occupied only for
/// actual app operations, never while waiting for a client to read or write.
final class MCPListener {
    private let source: DispatchSourceRead
    private let queue = DispatchQueue(label:"lingovault.mcp.accept")
    private let dir: URL
    private let lockFD: Int32
    private var stopped = false
    init(directory:URL, handler:@escaping @MainActor @Sendable (Data) async -> Data) throws {
        dir=directory
        try LocalWire.secure(directory,create:true)
        let lock=open(directory.appendingPathComponent("owner.lock").path,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard lock>=0 else { throw MCPFailure("Cannot lock the app bridge.") }
        guard flock(lock,LOCK_EX|LOCK_NB)==0 else { close(lock); throw MCPFailure("Another CuePip instance is serving MCP.") }
        lockFD=lock
        let path=directory.appendingPathComponent("app.sock").path
        var listener:Int32 = -1
        do {
            listener=try LocalWire.socketFD()
            unlink(path) // only the process holding owner.lock may remove a stale socket
            guard try LocalWire.address(directory,{ Darwin.bind(listener,$0,$1) })==0,
                  chmod(path,0o600)==0, Darwin.listen(listener,8)==0,
                  fcntl(listener,F_SETFL,O_NONBLOCK)==0 else { throw MCPFailure("Failed to listen on the app bridge.") }
        } catch { if listener>=0 { close(listener) }; unlink(path); close(lock); throw error }
        let fd=listener
        let workers=DispatchQueue(label:"lingovault.mcp.peers",attributes:.concurrent)
        let slots=DispatchSemaphore(value:8)
        source=DispatchSource.makeReadSource(fileDescriptor:fd,queue:queue)
        source.setEventHandler {
            let peer=accept(fd,nil,nil)
            guard peer>=0 else { return }
            LocalWire.configure(peer)
            _ = fcntl(peer,F_SETFL,0)
            guard LocalWire.sameUser(peer), slots.wait(timeout:.now()) == .success else { close(peer); return }
            workers.async {
                do {
                    let req = try LocalWire.receive(from: peer, limit: LocalWire.maxRequest)
                    Task { @MainActor in
                        let reply = await handler(req)
                        workers.async {
                            defer { close(peer); slots.signal() }
                            try? LocalWire.send(reply, to: peer, limit: LocalWire.maxReply)
                        }
                    }
                } catch {
                    close(peer); slots.signal() // Disconnect/timeout; never log request bodies.
                }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }
    func stop() {
        guard !stopped else { return }; stopped=true
        queue.sync { source.cancel() }
        unlink(dir.appendingPathComponent("app.sock").path); close(lockFD)
    }
    deinit { stop() }
}
