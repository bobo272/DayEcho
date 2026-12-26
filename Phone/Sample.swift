import Foundation

enum Sample {
    static func clips(_ day: Date) -> [Clip] {
        let examples = [
            ("08:35", 1340.0, "操作系统课讲了页面置换。LRU 会淘汰最长时间没有被访问的页面，和先进先出不一样。课后用相同访问序列分别计算缺页次数。"),
            ("11:12", 430, "图书测试小组今天确认了问题清单。我来整理三本书的测试结果，明天上午十点前发给小组。"),
            ("16:40", 930, "下午复习了启发式搜索，准备再做一道八数码题。明天下午在图书馆留四十分钟复习。")
        ]
        return examples.enumerated().map { index, item in
            Clip(id: "sample-\(index)", start: Clock.parse(Clock.day(day) + " " + item.0) ?? day,
                 duration: item.1, origin: "示例录音", hasAudio: false, text: item.2)
        }
    }
    static func entry(_ day: Date) -> JournalEntry {
        let tomorrow = Clock.day(Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day)
        let result = Digest(journal: "上午弄清了两种页面置换算法的区别，也和小组分好了图书测试任务。明天先交测试结果，下午再留一段时间做题。",
            notes: [
                .init(title: "操作系统 · 页面置换", body: "LRU 看最近访问时间，FIFO 看进入内存的先后。用同一组访问序列比较缺页次数。", sourceIDs: ["sample-0"]),
                .init(title: "小组讨论 · 图书测试", body: "问题清单已确定，负责汇总三本书的结果。", sourceIDs: ["sample-1"])
            ],
            tasks: [.init(title: "提交三本书的测试结果", due: tomorrow + " 10:00", sourceIDs: ["sample-1"]),
                    .init(title: "完成一道八数码练习", due: nil, sourceIDs: ["sample-2"])],
            plan: [.init(title: "整理并发出测试结果", start: tomorrow + " 09:00", minutes: 45),
                   .init(title: "图书馆 · 启发式搜索", start: tomorrow + " 15:00", minutes: 40)])
        return JournalEntry(digest: result, ids: clips(day).map(\.id))
    }
}
