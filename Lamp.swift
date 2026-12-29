import CryptoKit
import Foundation

private let maxAttempts = 5
private let retryDelay = 0.5
private let capacityRGB = 1
private let capacityTemperature = 2
private let capacityLuminance = 4

final class Lamp {
    private let host: String
    private let key: String
    private let session: URLSession
    private let queue = DispatchQueue(label: "lamp")
    private let lock = NSLock()
    private var pendingState: LampState?
    private var isSending = false
    private var isStopped = false

    init(hostname: String?) throws {
        let configFile = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/meross-light.json")
        guard let contents = try? Data(contentsOf: configFile),
              let json = try JSONSerialization.jsonObject(with: contents) as? [String: Any],
              let key = json["key"] as? String
        else { throw SyncError(description: "No device key yet. Run: meross-light login") }
        self.key = key
        guard let hostname = hostname ?? json["host"] as? String
        else { throw SyncError(description: "No light hostname saved. Run meross-light login again or pass --host") }
        host = try resolveIPv4Address(hostname)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        session = URLSession(configuration: configuration)
    }

    func readDigest() throws -> [String: Any] {
        let payload = try queue.sync { try sendCommand("GET", "Appliance.System.All", [:]) }
        guard let all = payload["all"] as? [String: Any], let digest = all["digest"] as? [String: Any]
        else { throw SyncError(description: "Unexpected status from the lamp: \(payload)") }
        return digest
    }

    func showLatest(_ state: LampState, onSent: @escaping (LampState) -> Void, onFailure: @escaping (Error) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        pendingState = state
        guard !isSending, !isStopped else { return }
        isSending = true
        queue.async { self.sendPendingStates(onSent: onSent, onFailure: onFailure) }
    }

    func stopAndRestore(_ digest: [String: Any]) throws {
        lock.withLock { isStopped = true }
        guard let light = digest["light"] as? [String: Any],
              let channels = digest["togglex"] as? [[String: Any]],
              let capacity = light["capacity"] as? Int
        else { throw SyncError(description: "Cannot restore the lamp from \(digest)") }
        let colorField = capacity & capacityRGB != 0 ? "rgb" : "temperature"
        let colorCapacity = capacity & capacityRGB != 0 ? capacityRGB : capacityTemperature
        let wasOn = channels.contains { $0["channel"] as? Int == 0 && $0["onoff"] as? Int == 1 }
        try queue.sync {
            try setLight(["capacity": colorCapacity | capacityLuminance, colorField: light[colorField] ?? 0,
                          "luminance": light["luminance"] ?? 100])
            try setPower(wasOn)
        }
    }

    private func takePendingState() -> LampState? {
        lock.withLock {
            let state = isStopped ? nil : pendingState
            pendingState = nil
            isSending = state != nil
            return state
        }
    }

    private func sendPendingStates(onSent: (LampState) -> Void, onFailure: (Error) -> Void) {
        while let state = takePendingState() {
            do {
                try sendWithRetries(state)
                onSent(state)
            } catch {
                onFailure(error)
                return
            }
        }
    }

    private func sendWithRetries(_ state: LampState) throws {
        var attempt = 1
        while true {
            do {
                if state.brightness == 0 {
                    try setPower(false)
                } else {
                    try setLight(["capacity": capacityRGB | capacityLuminance, "rgb": state.color.rgb,
                                  "luminance": state.brightness])
                }
                return
            } catch {
                if attempt == maxAttempts || lock.withLock({ isStopped }) { throw error }
                writeWarning("Attempt \(attempt)/\(maxAttempts) failed: \(error)")
                attempt += 1
                Thread.sleep(forTimeInterval: retryDelay)
            }
        }
    }

    private func setPower(_ isOn: Bool) throws {
        _ = try sendCommand("SET", "Appliance.Control.ToggleX", ["togglex": ["channel": 0, "onoff": isOn ? 1 : 0]])
    }

    private func setLight(_ values: [String: Any]) throws {
        let light = values.merging(["channel": 0, "gradual": 0]) { value, _ in value }
        _ = try sendCommand("SET", "Appliance.Control.Light", ["light": light])
    }

    private func sendCommand(_ method: String, _ namespace: String, _ payload: [String: Any]) throws -> [String: Any] {
        let messageID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let timestamp = Int(Date().timeIntervalSince1970)
        let signature = Insecure.MD5.hash(data: Data("\(messageID)\(key)\(timestamp)".utf8))
            .map { String(format: "%02x", $0) }.joined()
        let url = URL(string: "http://\(host)/config")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "header": ["messageId": messageID, "method": method, "from": url.absoluteString, "namespace": namespace,
                       "timestamp": timestamp, "payloadVersion": 1, "sign": signature] as [String: Any],
            "payload": payload,
        ])

        var result: Result<Data, Error> = .failure(SyncError(description: "No answer from the lamp"))
        let isDone = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, _, error in
            if let data { result = .success(data) } else if let error { result = .failure(error) }
            isDone.signal()
        }.resume()
        isDone.wait()

        guard let response = try JSONSerialization.jsonObject(with: result.get()) as? [String: Any],
              let header = response["header"] as? [String: Any], let answer = response["payload"] as? [String: Any]
        else { throw SyncError(description: "Unexpected answer from the lamp") }
        if header["method"] as? String == "ERROR" {
            throw SyncError(description: "The lamp refused the command: \(answer)")
        }
        return answer
    }
}

func writeWarning(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

private func resolveIPv4Address(_ hostname: String) throws -> String {
    var hints = addrinfo()
    hints.ai_family = AF_INET
    hints.ai_socktype = SOCK_STREAM
    var addresses: UnsafeMutablePointer<addrinfo>?
    let status = getaddrinfo(hostname, nil, &hints, &addresses)
    guard status == 0, let address = addresses else {
        throw SyncError(description: "Cannot find the lamp at \(hostname). Is it powered on?")
    }
    defer { freeaddrinfo(addresses) }
    var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    getnameinfo(address.pointee.ai_addr, address.pointee.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST)
    return String(cString: text)
}
