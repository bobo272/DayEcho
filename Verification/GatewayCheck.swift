import Foundation

@main
struct GatewayCheck {
    struct Failed: Error { let stage: String }

    static func main() async {
        do {
            let pair = try JSONDecoder().decode(Pairing.self, from: FileHandle.standardInput.readDataToEndOfFile())
            guard pair.valid, URL(string: pair.url)?.host == "127.0.0.1", !pair.pin.isEmpty else {
                throw Failed(stage: "只允许回环地址和临时配对信息")
            }
            if CommandLine.arguments.dropFirst().first == "--results" {
                try await checkQuestion(pair)
                try await checkResult(pair)
            } else if CommandLine.arguments.dropFirst().first == "--whisper" {
                try await checkWhisper(pair)
            } else {
                try await check(pair)
            }
        } catch let failure as Failed {
            print("失败 · \(failure.stage)")
            exit(1)
        } catch {
            let problem = error as NSError
            print("失败 · \(problem.domain) \(problem.code)")
            exit(1)
        }
    }

    static func checkWhisper(_ pair: Pairing) async throws {
        let initial = Gateway(pairing: pair)
        let status = try await initial.health()
        guard status.localWhisper, status.audioEnabled == false else { throw Failed(stage: "本机转写能力不符") }
        let remote = Pairing(url: "https://example.org", token: pair.token, pin: pair.pin)
        let unpinned = Pairing(url: pair.url, token: pair.token, pin: "")
        let local = Pairing(url: "https://192.168.1.20:8787", token: pair.token, pin: pair.pin)
        guard !Gateway(pairing: remote, verified: status).localWhisper,
              !Gateway(pairing: unpinned, verified: status).localWhisper,
              Gateway(pairing: local, verified: status).localWhisper else {
            throw Failed(stage: "Mac 转写必须限制在配对的本地地址")
        }
        let client = Gateway(pairing: pair, verified: status)
        let clip = Clip(id: UUID().uuidString, start: Date(), duration: 120, origin: "Apple Watch",
                        problem: "转写未完成", marks: [8], excludedFromSummary: true)
        var privateClip = clip
        privateClip.localOnly = true
        let data = Data("DAYECHO_WHISPER_SAMPLE".utf8)
        for (gateway, row) in [(initial, clip), (client, privateClip)] {
            do {
                _ = try await gateway.transcribeOnMac(data, clip: row)
                throw Failed(stage: "未经核验或仅限手机的录音被发送")
            } catch is Notice {}
        }
        let result = try await client.transcribeOnMac(data, clip: clip)
        guard result.id == clip.id, result.passages().map(\.start) == [0, 8.1],
              result.text == "课程\n星期五交作业。", result.marks == [8], !result.participates else {
            throw Failed(stage: "转写片段、时间点或汇总设置不符")
        }
        print("通过 · 仅配对 Mac 接收所选单段，简体文字和时间点匹配，保留标记和汇总设置")
    }

    static func checkQuestion(_ pair: Pairing) async throws {
        let initial = Gateway(pairing: pair)
        let status = try await initial.health()
        guard status.questions, status.acceptsContinue, status.digestBudget?.remaining == 2,
              let start = Clock.parse("2026-12-31 10:00") else { throw Failed(stage: "问答能力或预算不符") }
        let intro = "仅本机可见。"
        let quote = "周五晚八点交报告。"
        let clip = Clip(id: UUID().uuidString, start: start, duration: 180, origin: "Apple Watch",
                        text: intro + quote, cues: [.init(milliseconds: 0, utf8Offset: 0),
                        .init(milliseconds: 65_000, utf8Offset: intro.utf8.count)])
        let hit = Recall.Hit(clip: clip, excerpt: quote, offset: 65, missingWords: [])
        guard let query = RecordingQuestion("报告什么时候交？", selected: [hit]) else {
            throw Failed(stage: "未能生成选中摘录")
        }
        do {
            _ = try await initial.ask(query)
            throw Failed(stage: "未经能力核验就提交了问题")
        } catch is Notice {}
        let client = Gateway(pairing: pair, verified: status)
        for _ in 0..<2 {
            let reply = try await client.ask(query)
            guard reply.count == 1, reply.first?.clip.id == clip.id, reply.first?.offset == 65,
                  reply.first?.quote == "周五晚八点" else { throw Failed(stage: "引文或定位不正确") }
        }
        print("通过 · 仅选中原文参与问答，重复提交一次计费，定位到 01:05")
    }

    static func checkResult(_ pair: Pairing) async throws {
        let status = try await Gateway(pairing: pair).health()
        guard status.resultLookup, status.summary == "codex", status.audioEnabled == false,
              status.digestBudget?.remaining == 1, let start = Clock.parse("2026-12-31 10:00")
        else { throw Failed(stage: "取回测试服务状态不符") }
        let client = Gateway(pairing: pair, verified: status)
        let row = Clip(id: UUID().uuidString, start: start, duration: 0, origin: "手记",
                       hasAudio: false, text: "示例课程记录")
        let input = DigestRequest(day: row.day, clips: [row])
        let packet = try Gateway.Submission(input)
        let receipt = SummaryReceipt(mac: pair, provider: "codex")
        let marker = SubmittedSummary(body: packet.body, receipt: receipt)
        do {
            _ = try await client.recover(marker, for: input, using: "codex")
            throw Failed(stage: "不存在的结果被接受")
        } catch let failure as Notice where failure.message.contains("暂无可取回") {
            print("通过 · 取回未知结果时保留原文")
        }
        let first = try await client.digest(packet, using: "codex", receipt: receipt)
        for _ in 0..<2 {
            let saved = try await client.recover(marker, for: input, using: "codex")
            guard saved == first, saved.tasks.first?.sourceIDs == [row.id] else {
                throw Failed(stage: "取回内容或来源不符")
            }
        }
        let budget = try await client.health().digestBudget
        guard budget?.remaining == 0, budget?.used == 2 else { throw Failed(stage: "共用预算或取回次数错误") }
        print("通过 · 用完模拟预算后按编号取回两次，正文与来源不变")
        var other = row
        other.text = "另一条示例手记"
        let fresh = DigestRequest(day: row.day, clips: [other])
        do {
            _ = try await client.digest(.init(fresh), using: "codex",
                                        receipt: SummaryReceipt(mac: pair, provider: "codex"))
            throw Failed(stage: "预算耗尽后新请求仍然成功")
        } catch is Gateway.InitialBudgetRefusal {
            print("通过 · Mac 首轮预算不足，明确告知手机尚未调用模型")
        }
    }

    static func check(_ pair: Pairing) async throws {
        guard Gateway.diagnostic(LocalNetworkDenied()).contains("允许拾声访问本地网络"),
              Gateway.diagnostic(URLError(.timedOut)).contains("Mac 没有响应"),
              Gateway.diagnostic(URLError(.serverCertificateUntrusted)).contains("无法核验"),
              Gateway.diagnostic(URLError(.networkConnectionLost)).contains("Wi-Fi")
        else { throw Failed(stage: "连接提示不符合错误类型") }
        print("通过 · 分辨权限拒绝、超时、证书和网络中断")
        let health = try await Gateway(pairing: pair).health()
        guard health.acceptsContinue else { throw Failed(stage: "服务缺少大请求确认支持") }
        let client = Gateway(pairing: pair, verified: health)
        guard health.mode == "mock", health.summary == "mock", health.audioEnabled == false
        else { throw Failed(stage: "演示状态不符") }
        print("通过 · HTTPS 配对和健康检查")

        let wrongPin = Pairing(url: pair.url, token: pair.token, pin: String(repeating: "0", count: 64))
        do {
            _ = try await Gateway(pairing: wrongPin).health()
            throw Failed(stage: "错误的证书指纹被接受")
        } catch let error as URLError where [.cancelled, .secureConnectionFailed, .serverCertificateUntrusted,
                                              .userCancelledAuthentication].contains(error.code) {
            print("通过 · 错误证书指纹被拒绝")
        }
        let wrongKey = Pairing(url: pair.url, token: String(repeating: "x", count: 43), pin: pair.pin)
        do {
            _ = try await Gateway(pairing: wrongKey).health()
            throw Failed(stage: "错误的配对令牌被接受")
        } catch let error as Notice where error.message.contains("配对口令无效") {
            print("通过 · 错误配对令牌被拒绝")
        }

        let id = UUID().uuidString
        let transcript = try await client.transcribe(Data("DAYECHO_DEMO_V1".utf8), id: id)
        guard transcript.hasPrefix("【演示】"), let start = Clock.parse("2026-12-31 10:00") else {
            throw Failed(stage: "演示转写文本或时间解析不符")
        }
        print("通过 · M4A 占位输入与中文转写响应")
        let clip = Clip(id: id, start: start, duration: 10, origin: "演示", text: transcript)
        let input = DigestRequest(day: clip.day, clips: [clip])
        do {
            _ = try await client.digest(.init(input), using: "codex")
            throw Failed(stage: "汇总方式不匹配时未被拒绝")
        } catch let error as Notice where error.message.contains("汇总方式不符") {
            print("通过 · 检查之后切换汇总方式时拒绝请求")
        }
        var longClip = clip
        longClip.text = String(repeating: "虚构课程。", count: 18_000)
        let lesson = DigestRequest(day: longClip.day, clips: [longClip])
        do {
            _ = try await client.digest(.init(lesson), using: "codex")
            throw Failed(stage: "长课汇总方式不匹配时未被拒绝")
        } catch let error as Notice where error.message.contains("汇总方式不符") {
            print("通过 · 长课被拒绝时仍能收到原因")
        }
        let replay = try await client.digest(.init(lesson), using: health.summary)
        guard replay.notes.first?.sourceIDs == [id] else { throw Failed(stage: "长课提交失败") }
        print("通过 · 确认接收后上传长课")
        let digest = try await client.digest(.init(input), using: health.summary)
        guard digest.journal.hasPrefix("【演示】"), digest.notes.first?.sourceIDs == [id],
              digest.tasks.first?.sourceIDs == [id], digest.tasks.first?.due == nil,
              digest.plan.first?.start == "2027-01-01 09:00", digest.plan.first?.minutes == 30
        else { throw Failed(stage: "摘要来源、待办或次日计划不符") }
        print("通过 · 摘要解码、来源关联、待办及跨年次日计划")
    }
}
