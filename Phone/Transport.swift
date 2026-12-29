import Foundation
import Security
import CryptoKit
import Network
import dnssd

struct Notice: LocalizedError {
    let message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

struct LocalNetworkDenied: LocalizedError {
    var errorDescription: String? { "请在系统设置中允许拾声访问本地网络。" }
}

enum Connection {
    static let query: [String:Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "DayEcho",
        kSecAttrAccount as String: "gateway"
    ]
    static func read() -> Pairing? {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let p = try? JSONDecoder().decode(Pairing.self, from: data),
              p.valid else { return nil }
        return p
    }
    static func save(_ p: Pairing) throws {
        guard p.valid else { throw Notice("服务地址、证书指纹或配对令牌无效。") }
        let value = try JSONEncoder().encode(p)
        var q = query
        q[kSecValueData as String] = value
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        var status = SecItemAdd(q as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String:value] as CFDictionary)
        }
        if status != errSecSuccess { throw Notice("无法保存到钥匙串。") }
    }
    static func clear() throws {
        let code = SecItemDelete(query as CFDictionary)
        if code != errSecSuccess && code != errSecItemNotFound { throw Notice("移除配对失败。") }
    }
}

// A pinned endpoint may use the explicit, self-signed certificate paired by the user.
// No redirects and no trust exceptions for other certificates or hosts.
private final class SessionPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let endpoint: URL
    let fingerprint: String
    init(_ url: URL, pin: String) { endpoint = url; fingerprint = pin.lowercased() }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard !fingerprint.isEmpty else { completionHandler(.performDefaultHandling, nil); return }
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host.lowercased() == endpoint.host?.lowercased(),
              let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let cert = chain.first else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        let hash = SHA256.hash(data: SecCertificateCopyData(cert) as Data).map {String(format: "%02x", $0)}.joined()
        guard hash == fingerprint else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

// Bonjour announces a possible route. Only the original certificate pin authenticates the Mac.
private enum MacDiscovery {
    struct Route: Hashable {
        let name: String
        let ip: String

        init?(_ result: NWBrowser.Result) {
            guard case let .service(name, _, _, _) = result.endpoint,
                  name.hasPrefix("DayEcho-"), name.count == 24,
                  name.dropFirst(8).allSatisfy({ $0.isHexDigit }),
                  case let .bonjour(record) = result.metadata, record["v"] == "1",
                  let ip = record["addr"], isPrivate(ip) else { return nil }
            self.name = name
            self.ip = ip
        }
    }

    static func isPrivate(_ text: String) -> Bool {
        guard let address = IPv4Address(text), address.interface == nil else { return false }
        let octets = [UInt8](address.rawValue)
        guard octets.map(String.init).joined(separator: ".") == text else { return false }
        return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
    }

    static func browse(name: String? = nil, excluding oldIP: String? = nil) async throws -> [Route] {
        try Task.checkCancellation()
        let parameters = NWParameters.tcp
        parameters.prohibitedInterfaceTypes = [.cellular]
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_dayecho._tcp", domain: "local."),
                                using: parameters)
        let queue = DispatchQueue(label: "DayEcho.Bonjour")
        let results = AsyncThrowingStream<[Route], Error>(bufferingPolicy: .bufferingNewest(1)) { events in
            browser.stateUpdateHandler = { state in
                switch state {
                case .waiting(.dns(Int32(kDNSServiceErr_PolicyDenied))), .failed(.dns(Int32(kDNSServiceErr_PolicyDenied))):
                    events.finish(throwing: LocalNetworkDenied())
                case .failed:
                    events.finish(throwing: URLError(.cannotFindHost))
                case .cancelled: events.finish()
                default: break
                }
            }
            browser.browseResultsChangedHandler = { all, _ in
                let routes = all.compactMap(Route.init).filter {
                    (name == nil || name == $0.name) && $0.ip != oldIP
                }
                if !routes.isEmpty { events.yield(routes) }
            }
            queue.asyncAfter(deadline: .now() + 4) { events.finish() }
        }
        browser.start(queue: queue)
        defer { browser.cancel() }
        for try await routes in results {
            try Task.checkCancellation()
            return Array(Set(routes))
        }
        try Task.checkCancellation()
        return []
    }
}

struct Gateway {
    let pairing: Pairing
    typealias Health = ServiceHealth
    private let acceptsContinue: Bool
    private let resultLookup: Bool
    private let questions: Bool
    let localWhisper: Bool

    init(pairing: Pairing, verified status: Health? = nil) {
        self.pairing = pairing
        acceptsContinue = status?.acceptsContinue == true
        resultLookup = status?.resultLookup == true
        questions = status?.questions == true && status?.summary == "codex" && status?.mode == "live"
        let host = URL(string: pairing.url)?.host ?? ""
        localWhisper = status?.localWhisper == true && pairing.valid && !pairing.pin.isEmpty &&
            (MacDiscovery.isPrivate(host) || host == "127.0.0.1")
    }

    struct Transcript: Decodable { let text: String }
    struct ErrorReply: Decodable {
        let error: String
        let submitted: Bool?
    }

    struct InitialBudgetRefusal: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func health() async throws -> Health { try await call("health", timeout: 10) }

    func ask(_ request: RecordingQuestion) async throws -> [RecordingQuestion.Citation] {
        guard questions else { throw Notice("请更新 Mac 服务并确认已选用 Codex。") }
        let reply: RecordingQuestion.Reply = try await call("v1/ask", body: JSONEncoder().encode(request),
                                                           summary: "codex", timeout: 240)
        guard let points = request.verified(reply) else { throw Notice("回答中的引文与选中原文不符，已隐藏。") }
        return points
    }

    /// Read-only hints for the pairing screen. No credential is sent during browsing.
    static func discover() async throws -> [String] {
        let routes = try await MacDiscovery.browse()
        return Set(routes.map(\.name)).sorted()
    }

    static func diagnostic(_ error: Error) -> String {
        if error is LocalNetworkDenied { return error.localizedDescription }
        if let notice = error as? Notice { return notice.message }
        guard let problem = error as? URLError else { return "服务没有返回有效的配对信息，请检查 Mac 服务版本。" }
        let hint: String
        switch problem.code {
        case .cannotConnectToHost, .timedOut:
            hint = "Mac 没有响应。请唤醒 Mac，检查拾声服务和 Wi-Fi 互访设置。"
        case .networkConnectionLost, .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed:
            hint = "未连到 Mac。请检查本地网络权限和 Wi-Fi，访客网络可能阻止设备互访。"
        case .appTransportSecurityRequiresSecureConnection:
            hint = "系统拒绝了连接，请使用拾声生成的 HTTPS 配对信息。"
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .secureConnectionFailed,
             .serverCertificateHasUnknownRoot, .cancelled, .userCancelledAuthentication:
            hint = "无法核验 Mac 身份。请在自己的 Mac 上重新生成配对码并核对指纹。"
        default:
            hint = "无法连接 Mac。请核对网络和配对信息。"
        }
        return hint + "（" + String(problem.errorCode) + "）"
    }

    /// Retry only the idempotent health check. A POST always goes to a single verified endpoint.
    func resolve() async throws -> (Pairing, Health) {
        guard pairing.valid, !pairing.pin.isEmpty, let url = URL(string: pairing.url),
              url.port == 8787, let host = url.host, MacDiscovery.isPrivate(host) else {
            return (pairing, try await health())
        }
        do {
            return (pairing, try await call("health", timeout: 3))
        } catch let original as URLError {
            try Task.checkCancellation()
            let name = "DayEcho-" + pairing.pin.lowercased().prefix(16)
            let routes = try await MacDiscovery.browse(name: String(name), excluding: host)
            // The first request can be denied while iOS is showing its permission prompt.
            // Once Bonjour has been allowed, retry GET once even if the IP stayed the same.
            if routes.isEmpty && [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(original.code) {
                return (pairing, try await call("health", timeout: 5))
            }
            var reason: Error = original
            for route in routes.prefix(2) {
                try Task.checkCancellation()
                let updated = Pairing(url: "https://\(route.ip):8787", token: pairing.token, pin: pairing.pin)
                do {
                    let status: Health = try await Gateway(pairing: updated).call("health", timeout: 3)
                    return (updated, status)
                } catch let error as URLError {
                    try Task.checkCancellation()
                    reason = error
                }
            }
            if (reason as? URLError)?.code == .cancelled {
                throw Notice("无法确认 Mac 的证书，未发送资料。请核对配对信息。")
            }
            throw reason
        }
    }

    func transcribeOnMac(_ data: Data, clip: Clip) async throws -> Clip {
        guard localWhisper, clip.canRetryOnline, clip.restored == nil, UUID(uuidString: clip.id) != nil,
              Clip.fitsUpload(duration: clip.duration, bytes: data.count) else {
            throw Notice("无法使用配对 Mac 本机转写，未发送录音。")
        }
        let response: MacTranscript = try await call("v1/mac-transcribe", body: data, id: clip.id, timeout: 900)
        guard let result = response.preview(for: clip) else { throw Notice("录音编号、文字或时间点无效，未采用转写。") }
        return result
    }

    func transcribe(_ data: Data, id: String) async throws -> String {
        let value: Transcript = try await call("v1/transcribe", body: data, id: id)
        let result = value.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw Notice("未识别到文字，可手动编辑或重新尝试。") }
        return result
    }
    struct Submission {
        let input: DigestRequest
        let body: Data
        init(_ input: DigestRequest) throws {
            self.input = input
            body = try input.encodedBody()
        }
    }

    func digest(_ request: Submission, using summary: String, receipt: SummaryReceipt? = nil) async throws -> Digest {
        guard ["codex", "api", "mock"].contains(summary) else { throw Notice("不支持此汇总方式。") }
        if let receipt, !resultLookup || !receipt.accepts(mac: pairing, provider: summary) {
            throw Notice("连接已改变，请重新核对 Mac。")
        }
        let result: Digest = try await call("v1/digest", body: request.body, summary: summary,
                                            resultID: receipt?.id, timeout: 900)
        guard let checked = result.validated(against: request.input) else { throw Notice("没有生成正文。") }
        return checked
    }

    func recover(_ marker: SubmittedSummary, for input: DigestRequest, using summary: String) async throws -> Digest {
        guard resultLookup, let receipt = marker.receipt, marker.canRecover(input, mac: pairing, provider: summary)
        else { throw Notice("请核对原来的 Mac、整理方式和文字。") }
        let response: RecoveredSummary = try await call("v1/digest-result", summary: summary,
                                                        resultID: receipt.id, timeout: 20)
        guard let value = marker.checked(response, for: input) else {
            throw Notice("结果和上次提交的文字不匹配，未更改日志。")
        }
        return value
    }

    private func call<T:Decodable>(_ path: String, body: Data? = nil, id: String? = nil,
                                    summary: String? = nil, resultID: UUID? = nil,
                                    timeout: TimeInterval = 180) async throws -> T {
        try Task.checkCancellation()
        guard pairing.valid, let url = URL(string: pairing.url) else { throw Notice("请先完成服务配对。") }
        let policy = SessionPolicy(url, pin: pairing.pin)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = timeout
        if let host = url.host, MacDiscovery.isPrivate(host) {
            configuration.allowsCellularAccess = false
        }
        let session = URLSession(configuration: configuration, delegate: policy, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url.appendingPathComponent(path), timeoutInterval: timeout)
        request.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization")
        request.setValue(summary, forHTTPHeaderField: "X-DayEcho-Summary")
        request.setValue(resultID?.uuidString, forHTTPHeaderField: "X-DayEcho-Result-ID")
        if path == "health" {
            request.setValue("1", forHTTPHeaderField: "X-DayEcho-Questions")
            request.setValue("1", forHTTPHeaderField: "X-DayEcho-Results")
            request.setValue("1", forHTTPHeaderField: "X-DayEcho-Budget")
            request.setValue("100-continue", forHTTPHeaderField: "X-DayEcho-Expect")
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue(id == nil ? "application/json" : "audio/mp4", forHTTPHeaderField: "Content-Type")
            request.setValue(id, forHTTPHeaderField: "X-Clip-ID")
            if path == "v1/mac-transcribe" {
                request.setValue("small-v1", forHTTPHeaderField: "X-DayEcho-Whisper")
            }
            // Let the Mac reject a changed route without starting a large upload.
            if acceptsContinue && (path == "v1/ask" || path == "v1/mac-transcribe" || body.count >= 65_536) {
                request.setValue("100-continue", forHTTPHeaderField: "Expect")
            }
            request.httpBody = body
        }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard 200..<300 ~= code else {
            if code == 401 { throw Notice("配对口令无效。请在 Mac 上重新打开 ShowPairing.command 后扫码。") }
            let reply = try? JSONDecoder().decode(ErrorReply.self, from: data)
            // Older servers, provider limits and later layers cannot rule out a charged call.
            if path == "v1/digest", code == 429, let reply, reply.submitted == false {
                throw InitialBudgetRefusal(message: reply.error)
            }
            throw Notice(reply?.error ?? "服务请求失败（\(code)）。")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
