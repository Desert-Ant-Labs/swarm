import Foundation
import NIO
import NIOConcurrencyHelpers
@preconcurrency import NIOSSH

/// A channel handler that manages TTY (terminal) input/output for SSH command execution.
/// This handler processes both incoming and outgoing data through the SSH channel.
final class TTYHandler: ChannelDuplexHandler {
    typealias InboundIn = SSHChannelData
    typealias InboundOut = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = SSHChannelData

    /// Maximum allowed size for command response data
    let maxResponseSize: Int
    /// Flag to indicate if input should be ignored (e.g., when response size exceeds limit)
    var isIgnoringInput = false
    /// Buffer to store the command's response data
    var response = ByteBuffer()
    /// Promise that will be fulfilled with the final response
    let done: EventLoopPromise<ByteBuffer>
    /// Buffer to store error messages from stderr
    private var errorBuffer = ByteBuffer()
    /// Swarm patch: whether the host said how the command ended. A channel that closes without
    /// that was cut off, such as by a lost connection, and what it read so far isn't the output.
    private var ended = false
    
    init(
        maxResponseSize: Int,
        done: EventLoopPromise<ByteBuffer>
    ) {
        self.maxResponseSize = maxResponseSize
        self.done = done
    }
    
    func handlerAdded(context: ChannelHandlerContext) {
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { error in
            context.fireErrorCaught(error)
        }
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        switch event {
        case is SSHChannelRequestEvent.ExitSignal:
            ended = true
        case let status as SSHChannelRequestEvent.ExitStatus:
            ended = true
            if status.exitStatus != 0 {
                done.fail(SSHClient.CommandFailed(exitCode: status.exitStatus))
            }
        default:
            context.fireUserInboundEventTriggered(event)
        }
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        if !ended {
            done.fail(SSHClient.ChannelClosed())
        } else if errorBuffer.readableBytes > 0 {
            done.fail(TTYSTDError(message: errorBuffer))
        } else {
            done.succeed(response)
        }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let data = self.unwrapInboundIn(data)

        guard case .byteBuffer(var bytes) = data.data, !isIgnoringInput else {
            return
        }
        
        switch data.type {
        case .channel:
            if
                response.readableBytes + bytes.readableBytes > maxResponseSize
            {
                isIgnoringInput = true
                done.fail(CitadelError.commandOutputTooLarge)
                return
            }
            
            // Channel data is forwarded on, the pipe channel will handle it.
            response.writeBuffer(&bytes)
            return
        case .stdErr:
            errorBuffer.writeBuffer(&bytes)
        default:
            ()
        }
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let data = self.unwrapOutboundIn(data)
        context.write(self.wrapOutboundOut(SSHChannelData(type: .channel, data: .byteBuffer(data))), promise: promise)
    }
}

extension SSHClient {
    /// Swarm patch: a command's channel closed before the host said how the command ended.
    public struct ChannelClosed: Error {}

    /// Executes a command on the remote SSH server and returns its output.
    ///
    /// This method establishes a new channel, executes the specified command, and collects
    /// its output. The command execution is handled asynchronously and includes timeout protection
    /// for channel creation.
    ///
    /// - Parameters:
    ///   - command: The shell command to execute on the remote server
    ///   - maxResponseSize: Maximum allowed size for the command's output in bytes. 
    ///                     If exceeded, throws `CitadelError.commandOutputTooLarge`
    ///
    /// - Returns: A ByteBuffer containing the command's output
    ///
    /// - Throws:
    ///   - `CitadelError.channelCreationFailed` if the channel cannot be created within 15 seconds
    ///   - `CitadelError.commandOutputTooLarge` if the response exceeds maxResponseSize
    ///   - `SSHClient.CommandFailed` if the command returns a non-zero exit status
    ///   - `TTYSTDError` if there was output to stderr
    public func executeCommand(_ command: String, maxResponseSize: Int = .max) async throws -> ByteBuffer {
        let promise = eventLoop.makePromise(of: ByteBuffer.self)
        // Swarm patch: the command's channel closes when the awaiting task is cancelled, such as
        // by a timeout. Before, a timed out command kept its channel open until it ended on the
        // host, and enough of those used up the host's sessions per connection.
        let state = NIOLockedValueBox<(channel: Channel?, cancelled: Bool)>((nil, false))

        return try await withTaskCancellationHandler {
            if state.withLockedValue({ $0.cancelled }) { throw CancellationError() }
            let channel: Channel

            do {
                channel = try await eventLoop.flatSubmit { [eventLoop, sshHandler = session.sshHandler] in
                    let createChannel = eventLoop.makePromise(of: Channel.self)
                    sshHandler.value.createChannel(createChannel) { channel, _ in
                        channel.pipeline.addHandlers(
                            TTYHandler(
                                maxResponseSize: maxResponseSize,
                                done: promise
                            )
                        )
                    }

                    eventLoop.scheduleTask(in: .seconds(15)) {
                        createChannel.fail(CitadelError.channelCreationFailed)
                    }

                    return createChannel.futureResult
                }.get()
            } catch {
                promise.fail(error)
                throw error
            }

            // Cancelled while the channel opened: close it before anything runs on it.
            let cancelled = state.withLockedValue { state in
                state.channel = channel
                return state.cancelled
            }
            if cancelled {
                channel.close(promise: nil)
                promise.fail(CancellationError())
                throw CancellationError()
            }

            // We need to exec a thing.
            let execRequest = SSHChannelRequestEvent.ExecRequest(
                command: command,
                wantReply: true
            )

            let output = try await eventLoop.flatSubmit {
                channel.triggerUserOutboundEvent(execRequest).whenFailure { [channel] error in
                    channel.close(promise: nil)
                    promise.fail(error)
                }

                return promise.futureResult
            }.get()
            // A close from a cancel ends the handler with what it read so far, which isn't the output.
            if state.withLockedValue({ $0.cancelled }) { throw CancellationError() }
            return output
        } onCancel: {
            let channel = state.withLockedValue { state in
                state.cancelled = true
                return state.channel
            }
            // The promise fails at once, since the close waits for the host's reply,
            // which never comes on a dead connection.
            promise.fail(CancellationError())
            channel?.close(promise: nil)
        }
    }
}
