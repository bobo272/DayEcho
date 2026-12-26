#if !os(watchOS)
import Foundation

/// Installation and pairing are separate. Neither confirms current reachability or mic access.
enum WatchConnection: String, Sendable {
    case starting = "连接准备中"
    case unsupported = "此设备无法连接手表"
    case failed = "手表连接未完成"
    case unpaired = "尚未配对手表"
    case installing = "等待手表安装"
    case installed = "手表已配对"
    case switching = "正在切换手表"
    case storage = "手机未能接收录音"

    static func active(paired: Bool, installed: Bool) -> Self {
        guard paired else { return .unpaired }
        return installed ? .installed : .installing
    }

    var hint: String {
        switch self {
        case .starting, .switching: "手表连接准备中。可以先写手记或导入录音。"
        case .unsupported: "可以直接在这里写手记或导入录音。"
        case .unpaired: "可以直接写手记或导入录音。\n使用手表录音前，请先配对 Apple Watch。"
        case .failed: "打开「使用前检查」查看手表连接。\n也可以先写手记或导入录音。"
        case .installing: "请在 iPhone 的 Watch App 中安装「拾声」。\n安装前也可以写手记或导入录音。"
        case .installed: "在 Apple Watch 上打开「拾声」并开始记录。\n保存的片段会自动同步到这里。"
        case .storage: "请先检查 iPhone 剩余空间，再打开手表上的「拾声」查看待传片段。"
        }
    }
}

enum JournalSetup: Equatable {
    case notPaired, verifying, offline, demo, unknown, once, codex, apiOff, apiOn, changed

    init(connected: Bool, checking: Bool, health: ServiceHealth?, allowed: Bool, approved: String) {
        guard connected else { self = checking ? .verifying : .notPaired; return }
        guard let health else { self = checking ? .verifying : .offline; return }
        if health.mode == "mock" { self = .demo; return }
        guard let provider = health.textProvider else { self = .unknown; return }
        if allowed && provider != approved { self = .changed; return }
        if provider == "codex" { self = allowed ? .codex : .once }
        else { self = allowed ? .apiOn : .apiOff }
    }
}
#endif
