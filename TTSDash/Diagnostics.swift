import Foundation
import UIKit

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
}
