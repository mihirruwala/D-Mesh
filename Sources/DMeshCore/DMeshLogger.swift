import Foundation

public final class DMeshLogger: @unchecked Sendable {
    public static let shared = DMeshLogger()
    
    private let dateFormatter: DateFormatter
    private let lock = NSLock()
    
    public var onLogEntry: ((String) -> Void)?
    
    private init() {
        self.dateFormatter = DateFormatter()
        self.dateFormatter.dateFormat = "HH:mm:ss.SSS"
    }
    
    public func log(tag: String, message: String) {
        lock.lock()
        defer { lock.unlock() }
        let timestamp = dateFormatter.string(from: Date())
        let formatted = "[\(timestamp)] [\(tag)] \(message)"
        print(formatted)
        onLogEntry?(formatted)
    }
    
    public func discovery(_ message: String) {
        log(tag: "DISCOVERY", message: message)
    }
    
    public func identity(_ message: String) {
        log(tag: "IDENTITY", message: message)
    }
    
    public func connection(_ message: String) {
        log(tag: "CONNECTION", message: message)
    }
    
    public func send(_ message: String) {
        log(tag: "SEND", message: message)
    }
    
    public func receive(_ message: String) {
        log(tag: "RECEIVE", message: message)
    }
    
    public func ack(_ message: String) {
        log(tag: "ACK", message: message)
    }
    
    public func routing(_ message: String) {
        log(tag: "ROUTING", message: message)
    }
    
    public func storeAndForward(_ message: String) {
        log(tag: "STORE_FORWARD", message: message)
    }
    
    public func security(_ message: String) {
        log(tag: "SECURITY", message: message)
    }
    
    public func error(_ message: String) {
        log(tag: "ERROR", message: message)
    }
}
