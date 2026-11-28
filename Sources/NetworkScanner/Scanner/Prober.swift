import Foundation
import Network

/// Resumes a checked continuation exactly once, whichever callback (state, data, timeout) wins.
final class OneShot<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) { self.continuation = continuation }

    func resume(_ value: T) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}

enum Prober {
    enum TCPResult: Sendable {
        case open(ms: Double)
        case refused(ms: Double) // host is alive, port closed
        case silent
    }

    private static let queue = DispatchQueue(label: "scanner.probe", attributes: .concurrent)

    static func tcp(_ ip: String, port: UInt16, timeout: TimeInterval = 1.0) async -> TCPResult {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = max(1, Int(timeout.rounded(.up)))
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        let connection = NWConnection(host: NWEndpoint.Host(ip), port: NWEndpoint.Port(rawValue: port)!, using: params)
        let start = ContinuousClock.now
        let elapsed: @Sendable () -> Double = {
            let d = ContinuousClock.now - start
            return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        }

        let result: TCPResult = await withCheckedContinuation { cont in
            let once = OneShot(cont)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.resume(.open(ms: elapsed()))
                case .waiting(let error), .failed(let error):
                    if case .posix(let code) = error, code == .ECONNREFUSED || code == .ECONNRESET {
                        once.resume(.refused(ms: elapsed()))
                    } else if case .failed = state {
                        once.resume(.silent)
                    }
                case .cancelled:
                    once.resume(.silent)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { once.resume(.silent) }
        }
        connection.stateUpdateHandler = nil
        connection.cancel()
        return result
    }

    /// Sends one datagram and waits for a single reply.
    static func udp(_ ip: String, port: UInt16, payload: Data, timeout: TimeInterval = 1.5) async -> Data? {
        let connection = NWConnection(host: NWEndpoint.Host(ip), port: NWEndpoint.Port(rawValue: port)!, using: .udp)
        let reply: Data? = await withCheckedContinuation { cont in
            let once = OneShot(cont)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: payload, completion: .contentProcessed { _ in })
                    connection.receiveMessage { data, _, _, error in
                        once.resume(error == nil ? data : nil)
                    }
                case .failed, .cancelled:
                    once.resume(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { once.resume(nil) }
        }
        connection.stateUpdateHandler = nil
        connection.cancel()
        return reply
    }

    /// Fire-and-forget datagram; used only so the kernel performs ARP resolution for `ip`.
    static func nudge(_ ip: String) async {
        _ = await udp(ip, port: 9, payload: Data([0]), timeout: 0.15)
    }
}
