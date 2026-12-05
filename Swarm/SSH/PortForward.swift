import Foundation
import Citadel
import NIOCore
import NIOPosix
import NIOSSH

/// A host's loopback port, reachable here at 127.0.0.1:`port` over the pooled SSH
/// connection, the way `ssh -L` does it.
final class PortForward: @unchecked Sendable {
    let port: Int
    private let server: Channel

    private init(server: Channel, port: Int) {
        self.server = server
        self.port = port
    }

    static func open(to remotePort: Int, on host: Host) async throws -> PortForward {
        let bootstrap = ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.socketOption(.tcp_nodelay), value: 1)
            .childChannelInitializer { local in
                let relay = Relay()
                let ready = local.eventLoop.makePromise(of: Void.self)
                ready.completeWithTask {
                    try await local.pipeline.addHandler(relay)
                    do {
                        let client = try await ConnectionPool.shared.client(for: host)
                        let back = Relay()
                        let hold = await ConnectionPool.shared.holdChannel(on: host)
                        let remote: Channel
                        do {
                            remote = try await client.createDirectTCPIPChannel(
                                using: SSHChannelType.DirectTCPIP(
                                    targetHost: "127.0.0.1",
                                    targetPort: remotePort,
                                    originatorAddress: try SocketAddress(ipAddress: "127.0.0.1", port: 0))
                            ) { $0.pipeline.addHandler(back) }
                        } catch {
                            hold.release()
                            throw error
                        }
                        remote.closeFuture.whenComplete { _ in hold.release() }
                        back.connect(to: local)
                        relay.connect(to: remote)
                    } catch {
                        local.close(promise: nil)
                        throw error
                    }
                }
                return ready.futureResult
            }
        let server = try await bootstrap.bind(host: "127.0.0.1", port: 0).get()
        guard let port = server.localAddress?.port else {
            try? await server.close()
            throw SwarmError.other("Couldn't open a local port.")
        }
        return PortForward(server: server, port: port)
    }

    func close() {
        server.close(promise: nil)
    }

    deinit { server.close(promise: nil) }
}

/// One side of a forwarded connection: relays reads to its partner and closes both together.
/// The sides run on different event loops, so bytes go through the thread-safe partner channel.
private final class Relay: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer

    private let lock = NSLock()
    private var partner: Channel?
    private var waiting: [ByteBuffer] = []
    private var closed = false

    func connect(to channel: Channel) {
        lock.lock()
        partner = channel
        let pending = waiting
        waiting = []
        let isClosed = closed
        lock.unlock()
        if isClosed { channel.close(promise: nil); return }
        for buffer in pending { channel.write(buffer, promise: nil) }
        if !pending.isEmpty { channel.flush() }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let buffer = unwrapInboundIn(data)
        lock.lock()
        guard let partner else {
            waiting.append(buffer)
            lock.unlock()
            return
        }
        lock.unlock()
        partner.writeAndFlush(buffer, promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        closePartner()
        context.fireChannelInactive()
    }

    /// Closes fully on half-closure, which the SSH side allows but the screen protocol doesn't use.
    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let event = event as? ChannelEvent, event == .inputClosed {
            context.close(promise: nil)
            closePartner()
        }
        context.fireUserInboundEventTriggered(event)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
        closePartner()
    }

    private func closePartner() {
        lock.lock()
        closed = true
        let p = partner
        lock.unlock()
        p?.close(promise: nil)
    }
}
