import Foundation
import UIKit
import os

/// Do bo nho app dang chiem (MB). Day la dung con so ma iOS dung de quyet dinh giet app khi may thieu RAM
/// (app chay nen bi giet truoc khi app dang mo can them bo nho), nen ghi vao nhat ky de biet app an RAM the nao.
enum MemInfo {
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { p -> kern_return_t in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { q in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), q, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return -1 }
        return Int(info.phys_footprint / 1_048_576)
    }

    /// RAM con co the dung truoc khi iOS giet app (MB). Con so nho dan = sap bi giet.
    static func headroomMB() -> Int {
        let b = os_proc_available_memory()
        return b > 0 ? b / 1_048_576 : -1
    }
}

/// App dang o nen hay dang mo (de ghi nhat ky va ha tan so gui khi o nen). Doc duoc tu moi luong.
enum RunState {
    private static let lock = NSLock()
    private static var bg = false
    static var background: Bool {
        get { lock.lock(); defer { lock.unlock() }; return bg }
        set { lock.lock(); bg = newValue; lock.unlock() }
    }
}

/// Tinh trang may de ghi vao nhat ky: nong may / tiet kiem pin deu lam iOS cat bot CPU va mang cua app chay nen.
enum DeviceInfo {
    static func thermalText() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "bình thường"
        case .fair: return "hơi nóng"
        case .serious: return "NÓNG"
        case .critical: return "QUÁ NÓNG"
        @unknown default: return "?"
        }
    }

    static func lowPower() -> Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
}
