package vn.ttsdash.nav

/** Da ngon ngu: khoa = chuoi tieng Viet. Chuoi khong co ban dich giu nguyen. */
fun L(vi: String): String = if (Prefs.lang.value == "en") (EN[vi] ?: vi) else vi

fun Lf(vi: String, vararg args: Any?): String = String.format(L(vi), *args)

private val EN = mapOf(
    // Dev mode
    "Đã bật Dev mode" to "Dev mode enabled", "Còn %d lần nữa để bật Dev mode" to "%d more taps to enable Dev mode",
    "Đã kết nối PC giả lập (Wi-Fi)" to "Connected to PC simulator (Wi-Fi)", "Chế độ dùng thử" to "Trial mode",
    "Không có board, dữ liệu chỉ ghi vào nhật ký" to "No board, data is only written to the log",
    "Bật lên thì mục Dẫn đường mở được dù chưa kết nối board. Dữ liệu vẫn được tính và ghi vào nhật ký nhưng không có nơi nhận." to "Lets Navigate open without a board. Data is still computed and logged but has no receiver.",
    "Dùng thử khi chưa có board" to "Trial mode (no board)",
    "Thử nghiệm qua Wi-Fi (bản PC giả lập board)" to "Wi-Fi test (PC board simulator)",
    "Điện thoại và máy tính dùng chung Wi-Fi, nhập địa chỉ IP hiện trong cửa sổ TTS Dash trên máy tính (cổng 8765). Có thể nhập 2 IP (vd mạng nhà và mạng điện thoại phát ra): app thử cả hai cùng lúc, IP nào thông thì dùng." to "Put the phone and the computer on the same Wi-Fi and enter the IP shown in the TTS Dash window on the computer (port 8765). You can enter 2 IPs (e.g. home network and the phone's hotspot): the app tries both at once and uses the one that answers.",
    "IP máy tính 1, vd 192.168.1.20" to "Computer IP 1, e.g. 192.168.1.20", "IP máy tính 2 (dự phòng)" to "Computer IP 2 (backup)",
    "Ngắt kết nối Wi-Fi" to "Disconnect Wi-Fi", "Kết nối qua Wi-Fi" to "Connect over Wi-Fi",
    "Đang kết nối tới %s..." to "Connecting to %s...", "Đã kết nối tới PC %s" to "Connected to PC %s", "Mất kết nối tới PC %s" to "Lost connection to PC %s",
    "Chưa tới được PC: %s. Kiểm tra: cùng Wi-Fi, đúng IP, đã bấm Cho phép ở tường lửa Windows." to "Cannot reach the PC: %s. Check: same Wi-Fi, correct IP, and you allowed the app in Windows Firewall.",
    "Thử chỉ đường" to "Test navigation", "Tốc độ xe giả lập" to "Simulated speed",
    "Bật mô phỏng trong màn hình Dẫn đường (công tắc \"Mô phỏng chạy\" hiện khi đã chọn tuyến). Tốc độ này cũng được gửi tới board và quyết định mức zoom bản đồ." to "Turn on simulation in the Navigate screen (the \"Simulate driving\" switch appears once a route is chosen). This speed is also sent to the board and sets the map zoom.",
    "Trạng thái" to "Status", "đã kết nối %s" to "connected to %s", "đang quét" to "scanning", "đang kết nối" to "connecting",
    "đang xác thực" to "authenticating", "sai mật khẩu" to "wrong password", "chưa kết nối" to "not connected", "đã kết nối" to "connected",
    "có (mô phỏng)" to "yes (simulated)", "có" to "yes", "không" to "no", "Gói đã gửi" to "Packets sent",
    "Nhật ký" to "Log", "Tắt Dev mode" to "Turn off Dev mode",
    "Mở lại bằng cách bấm logo TTS Dash 10 lần liên tục ở màn hình chính." to "Re-enable by tapping the TTS Dash logo 10 times in a row on the home screen.",
    // Man hinh chinh
    "Dẫn đường" to "Navigate", "Kết nối board" to "Connect board", "Cài đặt" to "Settings",
    "Tin nhắn & nhạc" to "Messages & music", "Phiên bản %s" to "Version %s",
    "Đã kết nối %s" to "Connected to %s", "Chưa kết nối board" to "Board not connected",
    "Sẵn sàng dẫn đường" to "Ready to navigate", "Đang tìm board gần đây..." to "Looking for a nearby board...",
    "Đang kết nối..." to "Connecting...", "Sai mật khẩu kết nối" to "Wrong pairing password",
    "Bật nguồn board rồi bấm Kết nối" to "Power on the board, then tap Connect",
    "Hãy kết nối với board TTS Dash trước khi dùng chức năng dẫn đường." to "Connect to the TTS Dash board before using navigation.",
    "Kết nối ngay" to "Connect now", "Để sau" to "Later", "Kết nối" to "Connect",
    "Đang dẫn đường" to "Navigating", "Quay lại bản đồ" to "Back to map",
    // Ket noi
    "Kết nối board để bắt đầu" to "Connect the board to begin",
    "Cấp quyền Bluetooth và vị trí" to "Allow Bluetooth and location",
    "Ứng dụng cần Bluetooth để nói chuyện với board trên xe." to "The app needs Bluetooth to talk to the board on the vehicle.",
    "Bluetooth của điện thoại đang tắt. Hãy bật Bluetooth rồi quay lại đây." to "Bluetooth is off on this phone. Turn it on, then come back here.",
    "Đang xác thực..." to "Authenticating...", "Đang kết nối tới board..." to "Connecting to the board...",
    "Đang tìm board TTS Dash gần đây..." to "Looking for a nearby TTS Dash board...",
    "Bật nguồn board và đưa điện thoại lại gần." to "Power on the board and bring the phone close.",
    "Sai mật khẩu kết nối (mặc định là 0000). Nhập lại:" to "Wrong pairing password (default is 0000). Enter it again:",
    "Mật khẩu board" to "Board password", "Thử lại" to "Try again", "Quét lại" to "Scan again", "Quét" to "Scan",
    "Ngắt kết nối" to "Disconnect", "Quên board này" to "Forget this board",
    "Không kết nối được: %s" to "Could not connect: %s", "Thiết bị này không phải board TTS Dash." to "This device is not a TTS Dash board.",
    "Thiếu characteristic trên board (firmware cũ?)." to "Missing characteristic on the board (old firmware?).",
    "Đã kết nối" to "Connected", "Đang quét" to "Scanning", "Đang kết nối" to "Connecting", "Đang xác thực" to "Authenticating",
    "Sai mật khẩu" to "Wrong password", "Chưa kết nối" to "Not connected", "Trạng thái" to "Status",
    // Cai dat
    "Kết nối board" to "Connect board", "Tên thiết bị" to "Device name",
    "Tên mới (1-20 ký tự không dấu)" to "New name (1-20 characters, no accents)", "Đổi tên thiết bị" to "Rename device",
    "Board sẽ tự khởi động lại và quảng bá tên mới. Cần đang kết nối." to "The board will restart and advertise the new name. Must be connected.",
    "Mật khẩu kết nối" to "Pairing password", "Mật khẩu mới (4-16 ký tự không dấu)" to "New password (4-16 characters, no accents)",
    "Đổi mật khẩu kết nối" to "Change pairing password", "Mật khẩu app đang dùng" to "Password used by the app",
    "Mặc định 0000. Hãy đổi mật khẩu mặc định." to "Default is 0000. Please change the default password.",
    "Tên phải gồm 1 đến 20 ký tự không dấu." to "The name must be 1 to 20 characters, no accents.",
    "Mật khẩu phải gồm 4 đến 16 ký tự không dấu." to "The password must be 4 to 16 characters, no accents.",
    "Đã gửi tên mới. Board sẽ khởi động lại, app tự kết nối lại." to "New name sent. The board will restart and the app will reconnect.",
    "Đã đổi mật khẩu kết nối." to "Pairing password changed.", "Board sẽ khởi động lại để đổi giao diện." to "The board will restart to change its theme.",
    "Giữ màn hình sáng khi dẫn đường" to "Keep screen on while navigating",
    "Tránh đường cao tốc" to "Avoid highways", "Tránh trạm thu phí" to "Avoid toll stations", "Tuyến đường" to "Route",
    "Áp dụng cho lần tính đường tiếp theo. Nếu không có đường nào tránh được thì app dùng đường thường và báo trên màn hình." to
        "Applies to the next route calculation. If nothing can be avoided, the app uses the normal route and tells you on screen.",
    "Giao diện" to "Appearance", "Giao diện app" to "App theme", "Theo hệ thống" to "Follow system", "Sáng" to "Light", "Tối" to "Dark",
    "Màn hình board" to "Board screen", "Ngôn ngữ" to "Language",
    "Thông báo trên màn hình board" to "Notifications on the board screen",
    "Cho phép hiện thông báo tin nhắn và cuộc gọi" to "Show message and call notifications",
    "Cấp quyền đọc thông báo và nhạc" to "Grant notification & music access",
    "Đã cấp quyền đọc thông báo" to "Notification access granted", "Chưa cấp quyền đọc thông báo" to "Notification access not granted",
    "Cho phép app trả lời / từ chối cuộc gọi" to "Allow the app to answer / decline calls",
    "Android 13 trở lên: nếu hệ thống chặn, vào Cài đặt > Ứng dụng > TTS Dash > ⋮ > Cho phép cài đặt bị hạn chế, rồi cấp lại quyền đọc thông báo." to
        "Android 13+: if the system blocks it, go to Settings > Apps > TTS Dash > ⋮ > Allow restricted settings, then grant notification access again.",
    "Board hiện pop-up tin nhắn (SMS, Messenger, Zalo, Telegram, WhatsApp, Viber…) và cuộc gọi đến có nút Nghe / Từ chối, đồng thời điều khiển nhạc đang phát. App cần quyền đọc thông báo." to
        "The board shows pop-ups for messages (SMS, Messenger, Zalo, Telegram, WhatsApp, Viber…) and incoming calls with Answer / Decline buttons, and controls the music that is playing. The app needs notification access.",
    "Khóa Google Maps" to "Google Maps key",
    "Bản build này chưa có khóa Google Maps. Nhập khóa API (dùng cho tìm kiếm và chỉ đường); bản đồ vẫn cần khóa lúc build." to
        "This build has no Google Maps key. Enter an API key (used for search and routing); the map itself still needs a build-time key.",
    "Khóa API" to "API key", "Lưu khóa" to "Save key",
    "Thông tin" to "About", "Phiên bản" to "Version",
    // Dan duong
    "Tìm điểm đến (địa chỉ, quán, địa danh)" to "Search destination (address, shop, landmark)",
    "Bắt đầu dẫn đường" to "Start navigation", "Hủy tuyến" to "Cancel route", "Dừng dẫn đường" to "Stop navigation",
    "Mô phỏng chạy %d km/h" to "Simulate driving at %d km/h", "Đang chờ vị trí GPS..." to "Waiting for GPS location...",
    "Lệch tuyến, đang tính lại..." to "Off route, recalculating...", "Chưa có vị trí GPS. Đợi một chút rồi thử lại." to "No GPS location yet. Wait a moment and try again.",
    "Đang tính đường..." to "Calculating route...", "Không tìm thấy đường đi." to "No route found.",
    "Không có đường tránh được cao tốc / trạm thu phí, đang dùng đường thường." to "No route avoiding highways / toll stations; using the normal route.",
    "Lỗi tính đường: %s" to "Route error: %s", "Không tìm thấy kết quả cho \"%s\"." to "No results for \"%s\".",
    "Lỗi tìm kiếm: %s" to "Search error: %s", "Mô phỏng đã đến nơi." to "Simulation arrived.",
    
    "Chưa cấp quyền vị trí." to "Location permission not granted.", "%s • %d phút" to "%s • %d min", "%d phút" to "%d min",
    "Không có" to "None", "Đi thẳng" to "Go straight", "Rẽ trái" to "Turn left", "Rẽ phải" to "Turn right",
    "Chếch trái" to "Bear left", "Chếch phải" to "Bear right", "Quay đầu" to "U-turn", "Đến nơi" to "Arrive",
    "Đóng" to "Close",
    "Quét và kết nối lại" to "Scan and reconnect", "Cấp quyền Bluetooth" to "Allow Bluetooth", "Dẫn đường" to "Navigate",
    "Không bắt buộc: bạn có thể thoát app hoặc khóa màn hình, app vẫn chạy nền nhờ dịch vụ nền (có thông báo trên thanh trạng thái), nhận GPS và gửi chỉ dẫn tới board." to
        "Optional: you can leave the app or lock the screen; it keeps running through a background service (with a status-bar notification), reads GPS and sends guidance to the board.",
    "Tránh đường cấm xe máy: tính đường theo xe máy thay vì ô tô, không đi cao tốc, đường trên cao và những đường chỉ dành cho ô tô. Đường nào bản đồ chưa ghi cấm thì app không biết, nên vẫn phải để ý biển báo. Áp dụng cho lần tính đường tiếp theo (chọn lại đích hoặc dừng rồi dẫn đường lại)." to
        "Avoid roads closed to motorbikes: routes are planned for a motorbike instead of a car, keeping off highways, elevated roads and car-only roads. The app cannot know about roads the map has not marked as closed, so keep watching the signs. Applies to the next route calculation (pick the destination again, or stop and restart navigation).",
    "Tránh đường cấm xe máy" to "Avoid roads closed to motorbikes",
    "Không có đường nào tránh hết đoạn cấm xe máy, đang dùng đường cho ô tô. Hãy để ý biển cấm." to "No route avoids every road closed to motorbikes; using the car route. Watch for no-entry signs.",
    "Đường này vẫn còn đoạn cao tốc vì không tìm được đường tránh. Hãy để ý biển cấm xe máy." to "This route still has a highway section because no way around it was found. Watch for no-motorbike signs.",
    "Mặc định 0000. Nếu sửa ô cuối cùng thì lần kết nối sau app dùng mật khẩu đó. Hãy đổi mật khẩu mặc định." to
        "Default is 0000. If you edit the last field, the app uses that password on the next connection. Please change the default password.",
    "Board hiện pop-up tin nhắn (SMS, Messenger, Zalo, Telegram, WhatsApp, Viber…) và cuộc gọi đến có nút Nghe / Từ chối, đồng thời điều khiển nhạc đang phát. App cần quyền đọc thông báo. Android 13 trở lên: nếu hệ thống chặn, vào Cài đặt > Ứng dụng > TTS Dash > ⋮ > Cho phép cài đặt bị hạn chế, rồi cấp lại quyền." to
        "The board shows pop-ups for messages (SMS, Messenger, Zalo, Telegram, WhatsApp, Viber…) and incoming calls with Answer / Decline buttons, and controls the music that is playing. The app needs notification access. On Android 13+, if the system blocks it, go to Settings > Apps > TTS Dash > ⋮ > Allow restricted settings, then grant access again.",
    "Tên thiết bị" to "Device name", "Tên mới (1-20 ký tự không dấu)" to "New name (1-20 characters, no accents)",
    "Đích" to "Destination", "Không tên" to "Unnamed", "Cấp quyền vị trí" to "Allow location",
    "Mở cài đặt" to "Open settings", "Cấp quyền" to "Grant",
)
