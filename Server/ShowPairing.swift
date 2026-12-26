import AppKit
import CoreImage
import Foundation

// No clipboard, temporary image, remote rendering, or secret in the process arguments.
struct PairingDisplay {
    let code: CGImage
    let fingerprint: String
}

func pairingCode(_ data: Data) -> PairingDisplay? {
    guard data.count <= 1024,
          let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: String],
          fields.count == 3,
          let url = fields["url"], let address = URLComponents(string: url),
          let host = address.host, let port = address.port, (1...65535).contains(port),
          url == "https://\(host):\(port)",
          let pin = fields["pin"], pin.range(of: #"\A[a-f0-9]{64}\z"#, options: .regularExpression) != nil,
          let token = fields["token"], Set(token.utf8).count >= 10,
          token.range(of: #"\A[A-Za-z0-9_-]{32,128}\z"#, options: .regularExpression) != nil,
          let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
    let ip = host.split(separator: ".").compactMap { UInt8($0) }
    guard ip.count == 4, host == ip.map(String.init).joined(separator: "."),
          ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1])) || (ip[0] == 192 && ip[1] == 168)
    else { return nil }
    filter.setValue(data, forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let code = filter.outputImage else { return nil }
    let bounds = code.extent.insetBy(dx: -4, dy: -4)
    let white = CIImage(color: .white).cropped(to: bounds)
    let padded = code.composited(over: white)
    guard let image = CIContext().createCGImage(padded, from: bounds) else { return nil }
    return PairingDisplay(code: image, fingerprint: "\(pin.prefix(12))…\(pin.suffix(8))")
}

func loadCode() -> PairingDisplay? {
    let root = ProcessInfo.processInfo.environment["DAYECHO_STATE"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/DayEcho")
    let file = root.appendingPathComponent("pair.json")
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
          attrs[.type] as? FileAttributeType == .typeRegular,
          let owner = attrs[.ownerAccountID] as? NSNumber, owner.uint32Value == getuid(),
          let mode = attrs[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0,
          let size = attrs[.size] as? NSNumber, size.intValue <= 1024,
          let data = try? Data(contentsOf: file) else { return nil }
    return pairingCode(data)
}

final class CodeView: NSView {
    var code: CGImage?
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        guard let image = code, let canvas = NSGraphicsContext.current?.cgContext else { return }
        let scale = floor(bounds.width / CGFloat(image.width))
        let side = scale * CGFloat(image.width)
        let inset = floor((bounds.width - side) / 2)
        canvas.interpolationQuality = .none
        canvas.draw(image, in: NSRect(x: inset, y: inset, width: side, height: side))
    }
}

final class Presenter: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private let view = CodeView()
    private let clock = NSTextField(labelWithString: "")
    private var deadline = Date()
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let frame = NSRect(x: 0, y: 0, width: 430, height: 544)
        let panel = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "拾声 · 配对 Mac"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.delegate = self
        window = panel
        let credential = loadCode()
        view.code = credential?.code
        let title = NSTextField(labelWithString: view.code == nil ? "暂时无法读取配对码" : "用 iPhone 扫码配对")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        let prompt = NSTextField(labelWithString: view.code == nil ? "先运行 PlanA.command，再重新打开此窗口。" : "在「拾声」的 Mac 配对页，点「扫描 Mac 配对码」。")
        prompt.textColor = .secondaryLabelColor
        let done = NSButton(title: "关闭", target: self, action: #selector(finish))
        done.keyEquivalent = "\r"
        done.controlSize = .large
        let stack = NSStackView(views: [title, prompt])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        if let credential {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalToConstant: 300).isActive = true
            view.heightAnchor.constraint(equalToConstant: 300).isActive = true
            view.wantsLayer = true
            view.layer?.cornerRadius = 18
            view.layer?.masksToBounds = true
            stack.addArrangedSubview(view)
            let pin = NSTextField(labelWithString: "证书指纹  " + credential.fingerprint)
            pin.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
            stack.addArrangedSubview(pin)
            let warning = NSTextField(labelWithString: "二维码含服务口令，请勿截图或分享。")
            warning.font = .systemFont(ofSize: 13, weight: .medium)
            stack.addArrangedSubview(warning)
        }
        clock.textColor = .secondaryLabelColor
        clock.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        stack.addArrangedSubview(clock)
        stack.addArrangedSubview(done)
        let content = panel.contentView!
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                                     stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)])
        deadline = Date().addingTimeInterval(60)
        refresh()
        timer = Timer(timeInterval: 1, target: self, selector: #selector(tick(_:)), userInfo: nil, repeats: true)
        RunLoop.main.add(timer!, forMode: .common)
        for notice in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                       NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(hideForSleep(_:)), name: notice, object: nil)
        }
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func tick(_ timer: Timer) { refresh() }
    private func refresh() {
        let remaining = Int(ceil(deadline.timeIntervalSinceNow))
        if remaining <= 0 { finish(); return }
        clock.stringValue = view.code == nil ? "也可通过 Pair.command 复制配对信息。" :
            "\(remaining) 秒后自动关闭 · 关闭窗口不会撤销口令"
    }

    @objc private func hideForSleep(_ note: Notification) { finish() }
    @objc private func finish() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        view.code = nil
        NSApp.terminate(nil)
    }
}

if CommandLine.arguments.dropFirst().first == "--self-test" {
    // Only synthetic inputs. Do not construct NSApplication or touch any pairing files.
    let sample = "synthetic-only-" + UUID().uuidString
    let text = #"{"url":"https://192.168.1.8:8787","pin":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","token":"\#(sample)"}"#
    guard let value = pairingCode(Data(text.utf8)), value.fingerprint == "0123456789ab…89abcdef",
          let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil),
          let feature = detector.features(in: CIImage(cgImage: value.code).transformed(by: .init(scaleX: 8, y: 8))).first as? CIQRCodeFeature,
          feature.messageString == text,
          pairingCode(Data(text.replacingOccurrences(of: sample, with: String(repeating: "a", count: 40)).utf8)) == nil,
          pairingCode(Data(text.replacingOccurrences(of: "192.168.1.8", with: "8.8.8.8").utf8)) == nil,
          pairingCode(Data(text.replacingOccurrences(of: "{", with: #"{"unexpected":"value","#).utf8)) == nil else { exit(1) }
    print("配对码生成、回读与无效输入检查通过")
} else if CommandLine.arguments.count == 1 {
    let app = NSApplication.shared
    let presenter = Presenter()
    app.setActivationPolicy(.regular)
    app.delegate = presenter
    withExtendedLifetime(presenter) { app.run() }
} else { exit(2) }
