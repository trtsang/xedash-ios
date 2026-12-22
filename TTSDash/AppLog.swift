import Foundation
import MetricKit

/// Nhat ky hoat dong cua app (hien trong Dev mode). Giu toi da 800 dong gan nhat trong bo nho
/// va GHI RA FILE ngay tung dong, nen neu app bi sap thi lan mo sau van doc duoc dong cuoi cung truoc khi sap.
final class AppLog: ObservableObject {
    static let shared = AppLog()

    struct Entry: Identifiable {
        let id = UUID()
        let time: Date
        let tag: String
        let text: String
    }

    @Published private(set) var entries: [Entry] = []
    private let maxCount = 800
    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("ttsdash-log.txt")
    }()
    private let fileQueue = DispatchQueue(label: "ttsdash.log.file")
    private let fmtFull: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm:ss"
        return f
    }()

    private init() {
        // Doc nhat ky lan chay truoc (neu co) de thay no dung o dau khi bi sap.
        if let old = try? String(contentsOf: fileURL, encoding: .utf8), !old.isEmpty {
            let lines = old.split(separator: "\n", omittingEmptySubsequences: true).suffix(150)
            for l in lines { entries.append(Entry(time: Date(), tag: "TRUOC", text: String(l))) }
            // Giu file khong qua lon
            let keep = old.split(separator: "\n").suffix(1500).joined(separator: "\n") + "\n"
            try? keep.write(to: fileURL, atomically: true, encoding: .utf8)
        }
        let wasClean = UserDefaults.standard.object(forKey: "cleanExit") as? Bool ?? true
        UserDefaults.standard.set(false, forKey: "cleanExit")
        if !wasClean {
            add("SAP", "Lần chạy trước app bị thoát bất ngờ (sập). Các dòng [TRUOC] phía trên là nhật ký ngay trước lúc sập, dòng cuối cùng là bước đang làm dở.")
        }
    }

    /// Goi khi app dong binh thuong / xuong nen: khong tinh la sap.
    func markCleanExit(_ clean: Bool) { UserDefaults.standard.set(clean, forKey: "cleanExit") }

    /// Goi duoc tu moi luong.
    func add(_ tag: String, _ text: String) {
        let e = Entry(time: Date(), tag: tag, text: text)
        writeToFile(e)
        if Thread.isMainThread { append(e) } else { DispatchQueue.main.async { self.append(e) } }
    }

    private func writeToFile(_ e: Entry) {
        let line = "\(fmtFull.string(from: e.time)) [\(e.tag)] \(e.text)\n"
        // Dong bo de dong cuoi khong bi mat khi app sap ngay sau do (dong ghi it nen khong anh huong toc do)
        fileQueue.sync {
            guard let data = line.data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: fileURL) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: data)
            } else {
                try? data.write(to: fileURL)
            }
        }
    }

    private func append(_ e: Entry) {
        entries.append(e)
        if entries.count > maxCount { entries.removeFirst(entries.count - maxCount) }
    }

    /// Xuong nen: bo bot dong nhat ky giu trong RAM (file tren dia van day du) de app nhe nhat co the.
    func trimMemory(keep: Int = 120) {
        let work = {
            if self.entries.count > keep { self.entries.removeFirst(self.entries.count - keep) }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func clear() {
        entries.removeAll()
        fileQueue.sync { try? "".write(to: fileURL, atomically: true, encoding: .utf8) }
    }

    func line(_ e: Entry) -> String { "\(AppLog.fmt.string(from: e.time)) [\(e.tag)] \(e.text)" }

    var fullText: String { entries.map(line).joined(separator: "\n") }
}

/// Nhan bao cao sap do iOS gui lai (MetricKit) o lan mo sau va ghi vao nhat ky: loai loi + cac ham trong ngan xep.
final class CrashReporter: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashReporter()
    func start() { MXMetricManager.shared.add(self) }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads {
            for c in p.crashDiagnostics ?? [] {
                let sig = c.signal?.intValue ?? -1
                let exc = c.exceptionType?.intValue ?? -1
                let reason = c.terminationReason ?? ""
                AppLog.shared.add("SAP", "Báo cáo sập của iOS: exception=\(exc) signal=\(sig) \(reason) ver=\(c.applicationVersion)")
                if let js = String(data: c.callStackTree.jsonRepresentation(), encoding: .utf8) {
                    // Chi lay ten cac ham trong app (subFrames long nhau): cat gon de doc duoc
                    let names = js.components(separatedBy: "\"symbol\":\"").dropFirst().prefix(30).map { $0.prefix { $0 != "\"" } }
                    AppLog.shared.add("SAP", "Ngăn xếp: " + names.joined(separator: " <- "))
                    if names.isEmpty { AppLog.shared.add("SAP", "Ngăn xếp (thô): " + String(js.prefix(1500))) }
                }
            }
            // iOS tu bao khi app dung qua nhieu CPU hoac bi treo (day la dau hieu app nen bi bop CPU / se bi tat)
            for c in p.cpuExceptionDiagnostics ?? [] {
                let cpu = safeInt(c.totalCPUTime.converted(to: .seconds).value)
                let win = safeInt(c.totalSampledTime.converted(to: .seconds).value)
                AppLog.shared.add("SAP", "iOS báo app dùng quá nhiều CPU: \(cpu) s CPU trong \(win) s (ver \(c.applicationVersion))")
            }
            for h in p.hangDiagnostics ?? [] {
                let sec = safeInt(h.hangDuration.converted(to: .seconds).value)
                AppLog.shared.add("SAP", "iOS báo app bị treo \(sec) s (ver \(h.applicationVersion))")
            }
        }
    }

    /// Thong ke 24 gio cua iOS ve LY DO app bi tat khi dang o nen (het RAM, qua CPU, thieu RAM he thong, het gio tac vu nen...).
    /// Day la bang chung ro nhat cho cau hoi "vi sao chay nen mot luc thi mat chi dan".
    func didReceive(_ payloads: [MXMetricPayload]) {
        for p in payloads {
            guard let ex = p.applicationExitMetrics else { continue }
            let bg = ex.backgroundExitData
            let fg = ex.foregroundExitData
            var t = "Lý do iOS tắt app (thống kê 24 giờ) - lúc chạy nền: bình thường \(bg.cumulativeNormalAppExitCount)"
            t += ", hết RAM \(bg.cumulativeMemoryResourceLimitExitCount)"
            t += ", thiếu RAM hệ thống \(bg.cumulativeMemoryPressureExitCount)"
            t += ", quá CPU \(bg.cumulativeCPUResourceLimitExitCount)"
            t += ", watchdog \(bg.cumulativeAppWatchdogExitCount)"
            t += ", hết giờ tác vụ nền \(bg.cumulativeBackgroundTaskAssertionTimeoutExitCount)"
            t += ", bất thường \(bg.cumulativeAbnormalExitCount)"
            t += " | lúc đang mở: bình thường \(fg.cumulativeNormalAppExitCount)"
            t += ", hết RAM \(fg.cumulativeMemoryResourceLimitExitCount)"
            t += ", watchdog \(fg.cumulativeAppWatchdogExitCount)"
            t += ", bất thường \(fg.cumulativeAbnormalExitCount)"
            AppLog.shared.add("THOAT", t)
        }
    }
}
