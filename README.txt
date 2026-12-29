# TTS Dash cho iPhone — Phần 1: build IPA và cài lên iPhone (chỉ cần Windows)

Mục tiêu của phần này: có một app "Hello" cài được lên iPhone 13 của bạn. Khi bước này chạy được, các phần sau (Bluetooth, bản đồ, dẫn đường) chỉ là thay code rồi build lại theo đúng quy trình này.

Quy trình: **GitHub Actions** (máy Mac trên mạng) build ra file `.ipa` chưa ký → bạn tải về Windows → **Sideloadly** ký bằng Apple ID của bạn và cài vào iPhone.

## A. Build IPA trên GitHub (làm 1 lần, sau đó chỉ cần bấm nút)

1. Vào https://github.com và tạo tài khoản (miễn phí).
2. Tạo repository mới: nút **New**, tên `tts-dash-ios`, chọn **Public**, bấm **Create repository**.
   (Chọn Public vì code không có bí mật nào. Repo private vẫn được nhưng máy Mac tính phút nhiều hơn.)
3. Giải nén file zip này. Trong repo vừa tạo, bấm **uploading an existing file**, kéo cả thư mục vào: `project.yml`, thư mục `TTSDash`, và thư mục ẩn **`.github`**. Bấm **Commit changes**.
   - Nếu Windows không cho kéo thư mục `.github` (do tên bắt đầu bằng dấu chấm): bấm **Add file → Create new file**, gõ tên `.github/workflows/build-ipa.yml`, dán nội dung file `build-ipa.yml` vào, rồi Commit.
4. Vào tab **Actions**. Nếu GitHub hỏi bật Actions thì bấm bật. Chọn workflow **Build IPA** ở cột trái → **Run workflow** → **Run workflow**.
5. Chờ khoảng 3–8 phút đến khi có dấu tích xanh. Bấm vào lần chạy đó, kéo xuống mục **Artifacts**, tải **TTSDash-ipa**. Giải nén sẽ có `TTSDash.ipa`.
   - Nếu có dấu X đỏ: bấm vào bước bị lỗi, chụp màn hình phần log đỏ gửi mình.

## B. Cài lên iPhone bằng Sideloadly

Làm một lần:

1. Trên Windows, nếu đang có **iTunes** hoặc **iCloud** cài từ Microsoft Store thì gỡ đi. Cài bản **tải từ apple.com** (iTunes 64-bit và iCloud). Sideloadly cần hai thứ này để nhận iPhone.
2. Tải và cài **Sideloadly** từ https://sideloadly.io.
3. Khuyến nghị: dùng một **Apple ID phụ** chỉ để ký app, đừng dùng Apple ID chính.

Mỗi lần cài:

1. Cắm iPhone vào PC bằng cáp, mở khóa máy, chọn **Tin cậy máy tính này**.
2. Mở Sideloadly, kéo `TTSDash.ipa` vào ô IPA. Chọn iPhone ở mục thiết bị.
3. Nhập Apple ID, bấm **Start**, nhập mật khẩu (và mã xác thực 2 lớp nếu có).
4. Nếu iPhone báo cần **Developer Mode**: vào **Cài đặt → Quyền riêng tư & Bảo mật → Chế độ nhà phát triển**, bật, máy sẽ khởi động lại, sau đó bấm Bật lần nữa.
5. Vào **Cài đặt → Cài đặt chung → VPN & Quản lý thiết bị** (tên có thể hơi khác), chọn Apple ID của bạn, bấm **Tin cậy**.
6. Mở app **TTS Dash** trên màn hình chính.

**Kết quả mong đợi:** màn hình có biểu tượng la bàn, dòng chữ xanh "Phần 1: cài đặt thành công", phiên bản, số build và phiên bản iOS. Số build tăng sau mỗi lần chạy workflow, nhìn số này là biết bạn đang chạy bản mới nhất.

## C. Giới hạn của Apple ID miễn phí

- App hết hạn sau **7 ngày**: mở Sideloadly, cài lại cùng file `.ipa` với cùng Apple ID (đừng xóa app trước, để giữ dữ liệu).
- Tối đa **3 app** sideload cùng lúc.
- Bundle ID `vn.ttsdash.nav` có thể bị Sideloadly đổi nếu trùng người khác; không sao.
- Một số tính năng cần tài khoản trả phí (ví dụ thông báo đẩy, một số extension). Chế độ chạy nền Bluetooth và vị trí mình định dùng ở phần sau chỉ là khai báo trong Info.plist; mình sẽ kiểm tra lại ở phần 5.

## D. Lỗi thường gặp

| Hiện tượng | Cách xử lý |
|---|---|
| Sideloadly báo "Device not detected" | Cắm lại cáp, mở khóa iPhone, bấm Tin cậy; kiểm tra đã cài iTunes/iCloud từ apple.com |
| Lỗi đăng nhập Apple ID / "Guru Meditation" | Thử Apple ID phụ, bật xác thực 2 lớp, thử lại sau vài phút |
| App mở lên rồi đóng ngay, hoặc báo "chưa tin cậy" | Làm bước B.5 (Tin cậy) |
| Workflow đỏ ở bước "Build" | Chụp log gửi mình |
| Không thấy Artifacts | Cuộn xuống cuối trang của lần chạy; artifact hết hạn sau một thời gian, chạy lại workflow |

## Cấu trúc

```
project.yml                     định nghĩa project (XcodeGen tạo .xcodeproj trong CI)
TTSDash/TTSDashApp.swift          điểm vào app
TTSDash/ContentView.swift        màn hình "Hello"
.github/workflows/build-ipa.yml build trên máy Mac của GitHub, ra TTSDash.ipa
```

## E. Bản 0.10.0: bớt ăn RAM, chạy nền ổn hơn

Trước đây bản đồ 3D nghiêng 50 độ + vẽ lại giao diện ~10 lần/giây làm iPhone nóng, giật, và iOS giết app khi bạn ra ngoài dùng app khác (app ăn nhiều RAM nhất nên bị tắt đầu tiên). Bản này:

- Bản đồ phẳng, bỏ hiệu ứng làm mờ trên bản đồ, camera chỉ cập nhật tối đa 1 lần/giây và chỉ khi xe thật sự di chuyển.
- Giao diện chỉ cập nhật 2 lần/giây (việc tính và gửi cho board vẫn chạy đúng tần số cài trong Dev mode).
- Ra ngoài app: tự gỡ bản đồ khỏi bộ nhớ, giảm nhật ký giữ trong RAM. Dẫn đường và gửi chỉ đường cho board vẫn chạy ngầm. Không dẫn đường thì tắt GPS khi ra ngoài.
- Lưu chuyến đi đang dẫn. Nếu iOS vẫn lỡ tắt app, lần mở sau (hoặc iOS tự mở lại khi xe di chuyển, nếu quyền vị trí là "Luôn luôn") app tự tính lại đường tới đích và dẫn tiếp. Chuyến đi cũ quá 2 giờ, đã tới nơi, hoặc đã khôi phục 3 lần liền mà vẫn lỗi thì bỏ.

Nên cài đặt trên iPhone: **Cài đặt → TTS Dash → Vị trí = "Luôn luôn"**, bật **Vị trí chính xác**, bật **Làm mới ứng dụng trong nền**. Tắt **Chế độ nguồn điện thấp** khi đi đường dài.

Xem app ăn bao nhiêu RAM: bật Dev mode, vào **Xem nhật ký**, tìm các dòng có nhãn `RAM` (mỗi 30 giây khi đang dẫn đường, ghi rõ app đang mở hay chạy nền) và `APP`. Màn hình Dev mode có thêm dòng "RAM app đang dùng", "Chạy nền / quyền vị trí" và "Chuyến đi đã lưu". Nếu app vẫn bị tắt, gửi mình mấy dòng nhật ký cuối (dòng `RAM` cuối cùng trước lúc bị tắt cho biết app đang dùng bao nhiêu MB).

## F. Bản 0.12.0: gửi chỉ đường bền hơn khi chạy nền (Zalo, v.v.)

Hiện tượng: chuyển sang app khác (Zalo...) một lúc thì bản đồ trên board giật, rồi mất đường nhánh, lâu nữa thì mất cả chỉ đường. Bản này giảm tải cho app lúc chạy nền để iOS ít bóp CPU/Bluetooth của app hơn:

- Đường nhánh (OpenStreetMap): phần chọn lọc nặng chỉ làm vài giây một lần (khi xe đi thêm ~1/4 tầm nhìn, quay hơn 7 độ hoặc có dữ liệu OSM mới) ở luồng nền; mỗi khung gửi chỉ chiếu lại kết quả đã chọn sang vị trí/hướng hiện tại (vài trăm điểm), không còn quét lại cả nghìn đoạn đường 10 lần/giây.
- Khi Bluetooth đang nghẽn, app bỏ luôn cả việc tính khung đó (trước đây vẫn tính rồi mới bỏ).
- Lúc chạy nền, tần số gửi bản đồ hạ xuống tối đa 6 khung/giây (mở lại app thì trở về tần số trong Dev mode).
- Tải đường nhánh OSM bền hơn: nhận được kết quả rỗng thì giữ dữ liệu cũ thay vì xóa; có "tác vụ nền" riêng để iOS không cắt giữa lúc đang tải.
- Nhật ký chẩn đoán mới (Dev mode -> Xem nhật ký): mỗi 30 giây có dòng `NEN` ghi nhịp gửi có bị trễ không, GPS có bị cách quãng không, hàng đợi Bluetooth, máy có nóng / bật tiết kiệm pin không, RAM còn trống, số lần tải OSM thành công/thất bại. Dòng `BLE` ghi lúc kết nối/mất kết nối kèm đang chạy nền hay đang mở. Dòng `THOAT` (iOS gửi lại sau ~1 ngày) cho biết iOS đã tắt app vì lý do gì (hết RAM, quá CPU...).

Nếu vẫn bị: dẫn đường, ra Zalo khoảng 5-10 phút cho tới khi board mất đường, mở lại app, vào Xem nhật ký, bấm sao chép rồi gửi mình toàn bộ (đặc biệt các dòng `NEN`, `BLE`, `DUONG`, `RAM`).

## G. Bản 0.13.0 + firmware v0.16: đường nhánh gửi thưa (giao thức bản đồ 2)

Trước đây app gửi lại TOÀN BỘ đường nhánh/hồ nước 10 lần/giây (~10-18 KB/giây qua Bluetooth), nên khi Bluetooth bị chậm (app chạy nền, điện thoại đang phát nhạc qua tai nghe Bluetooth...) thì phần nặng nhất là đường nhánh rớt trước, rồi tới bản đồ, rồi tới chỉ đường.

Bản này (cần nạp firmware v0.16 cho board; board cũ vẫn chạy bình thường như 0.12.0):
- Board báo cho app biết nó hiểu "giao thức 2" ngay khi kết nối (dòng nhật ký `BLE: board dùng giao thức bản đồ 2`).
- App chỉ gửi tập đường nhánh/hồ nước mỗi vài giây (khi xe đi thêm ~1/4 tầm nhìn, quay > 7 độ, hoặc có dữ liệu OSM mới; và gửi lại mỗi 6 giây phòng rớt gói), tọa độ theo vị trí xe lúc chọn. Mỗi khung bản đồ chỉ kèm thêm 7 byte "xe đã dịch chuyển/xoay bao nhiêu so với lúc chọn" để board tự dịch tập đường nhánh theo xe. Lưu lượng Bluetooth cho đường nhánh giảm khoảng 15-20 lần.
- Board giữ tập đường nhánh tới 20 giây (cũ: 4 giây), nhưng bản đồ chính vẫn phải mới hơn 4 giây mới hiển thị.
- Nếu tập đường nhánh và bản đồ lệch mã (tập mới chưa tới / rớt gói) thì board giữ hình cũ 1,5 giây rồi ẩn đường nhánh tới khi khớp lại.
- Kết nối Wi-Fi tới máy tính giả lập vẫn dùng giao thức 1 (như cũ).

Nhật ký `NEN` (30 giây một dòng) có thêm "giao thức N" và "gửi X tập đường nhánh (Y B)".

## H. Bản 0.13.1: sửa lỗi "iPhone báo đã kết nối board nhưng app báo chưa kết nối"

Hiện tượng: Cài đặt → Bluetooth của iPhone báo board "Đã kết nối", icon điện thoại trên board sáng, nhưng app báo "Chưa kết nối board" và đồng hồ trên board hiện `--:--`.

Nguyên nhân hay gặp: iPhone (hoặc app cũ / iOS) đang giữ kết nối với board ở mức hệ thống. Board đã có kết nối thì KHÔNG quảng bá nữa, nên app cài mới (chưa nhớ board) quét mãi không thấy. App không xác thực thì board cũng chưa xin ghép đôi nên không đọc được giờ iPhone.

Bản này:
- Khi chưa nhớ board, và trong lúc quét (cứ 2 giây hỏi lại), app hỏi iOS danh sách thiết bị đang kết nối có dịch vụ TTS Dash (`retrieveConnectedPeripherals`). Chỉ có 1 board thì nối thẳng; nhiều board thì hiện trong danh sách với chữ "đã nối với iPhone, bấm để dùng".
- Bắt tay 3 bước (khám phá dịch vụ → đặc tính → xác thực/đọc trạng thái) có đồng hồ canh gác: bước nào quá 12-20 giây không phản hồi thì ngắt và nối lại (tối đa 3 lần), rồi báo rõ kẹt ở bước nào + cách gỡ. Trước đây lỗi ở các bước này bị bỏ qua im lặng nên app đứng mãi.
- Màn hình chính và màn hình Kết nối hiện bước đang chạy ("Khám phá dịch vụ (1/3)"...) và thông báo lỗi; thêm nút "Hủy và thử lại" (quên board đã lưu, quét lại từ đầu).
- Lỗi CoreBluetooth được dịch ra tiếng Việt, đặc biệt "iPhone báo board đã xóa thông tin ghép đôi" (cách gỡ: Cài đặt → Bluetooth → (i) cạnh TTS Dash → Quên thiết bị này).
- Nhật ký (nhãn `BLE`) ghi từng bước bắt tay: đặc tính tìm thấy, gửi mật khẩu, đã xác thực / bị từ chối, bước nào kẹt.
- App gửi giờ địa phương xuống board (lệnh 0x20 trên kênh sự kiện, giống app Android) ngay khi xác thực xong và mỗi 2 phút, nên đồng hồ trên board hiện kể cả khi iPhone chưa ghép đôi / chưa cho board đọc giờ (CTS).

## J. Bản 0.15.0 + firmware v0.26: đổi ảnh nền màn hình board từ điện thoại
- Ô mới "Ảnh nền" ở màn hình chính (và dòng "Ảnh nền màn hình board" trong Cài đặt → Giao diện): chọn ảnh bất kỳ trong thư viện ảnh (không cần cấp quyền thư viện, dùng bộ chọn ảnh của iOS),
  kéo / chụm để chọn khung cắt đúng tỉ lệ 480×272 của màn hình board, chỉnh độ tối, bấm "Gửi lên board làm ảnh nền".
- App cắt ảnh theo khung, nén JPEG baseline 480×272 (hạ chất lượng dần cho tới khi ≤ ~110 KB), gửi qua Bluetooth bằng kênh ART (mã lệnh 0x50…0x54) kèm CRC-32;
  board kiểm tra, giải mã, lưu vào vùng flash riêng (còn sau khi tắt nguồn) và vẽ phía sau các ô số liệu. Board báo lại trạng thái / kết quả qua ACTION 0x07 / 0x08.
- Khung xem trước có dải xám cuối khung: thanh tab của board (cao 36 / 272) che phần này nên đừng đặt chi tiết quan trọng ở đó. Thanh "Độ tối" áp dụng ngay trên board
  (ảnh được pha về màu nền của giao diện sáng / tối), nút "Xóa ảnh nền trên board" đưa board về nền đặc.
- Cần firmware v0.26 trở lên và bảng phân vùng v0.24+ (có vùng `wall`). Board cũ hơn: ô "Ảnh nền" báo cần nạp lại; app không gửi gì.
- Ảnh bìa nhạc và ảnh nền dùng chung kênh ART: khi đang gửi ảnh nền, ảnh bìa nhạc chờ gửi xong mới đi tiếp.

## I. Bản 0.14.0 + firmware v0.20: màn "Tin nhắn & nhạc" thật, nhạc / tin nhắn không còn kẹt "chưa kết nối điều khiển nhạc"
Nhạc (AMS), tin nhắn và cuộc gọi (ANCS) đi thẳng iPhone → board bằng Bluetooth, không qua app. Chúng chỉ chạy khi liên kết đã ghép đôi / mã hóa, mà trước đây
chỉ app mới kích hoạt bước đó (khi gửi mật khẩu) nên iPhone đã ghép đôi mà app chưa gắn vào được thì board đứng im. Bản này:
- Nút "Tin nhắn & nhạc" ở màn hình chính mở được (trước đây là ô "Sắp có"). Màn hình hiện 4 dòng trạng thái do board báo: nối board, ghép đôi Bluetooth,
  điều khiển nhạc, tin nhắn & cuộc gọi, kèm cách sửa từng bước và nút "Ghép đôi lại / thử nối nhạc lại" (cần firmware v0.20 trở lên).
- Khi nối board, app báo iOS là board cần ANCS (CBConnectPeripheralOptionRequiresANCS): iOS tự ghép đôi và hỏi "Chia sẻ thông báo hệ thống",
  không phải đợi board. Tắt được trong Dev mode ("Yêu cầu iPhone ghép đôi khi nối board") nếu gặp lỗi ghép đôi.
- Tìm board mà iOS đang giữ kết nối hệ thống chắc hơn: hỏi thêm theo dịch vụ chung (1800 / 1801 / 180A), lọc theo id đã lưu, tên đã lưu hoặc tên bắt đầu bằng "tts".
- Nhật ký ghi lại trạng thái nhạc / tin nhắn board báo và việc iPhone cho / không cho chia sẻ thông báo.

## Bản 0.16.0: chỉ đường làm lại (cần firmware board v0.31 để có đủ)

- Sửa lỗi gốc của lời báo rẽ: MapKit ghi lời chỉ dẫn cho CUỐI mỗi bước, app cũ hiểu là đầu bước nên tới ngã rẽ nào cũng hiện lời của ngã rẽ sau. Bản này đặt đúng chỗ, mỗi tuyến tự đối chiếu lời "trái/phải" với hình dạng tuyến và ghi kết quả vào nhật ký (`TUYEN ... lời chỉ dẫn khớp chỗ rẽ trên bản đồ 7/7`). Board firmware cũ cũng được sửa phần này.
- Giao thức 3 (thư mục `TTSDash/Nav3`): app gửi cả tuyến + bản đồ quanh tuyến xuống board một lần, sau đó mỗi lần GPS chỉ gửi 1 gói 25 byte. Board tự vẽ mượt và tự đếm khoảng cách tới chỗ rẽ. App chạy nền nhẹ hơn nhiều (2 nhịp/giây thay vì 10).
- Bản đồ nền lấy từ OpenFreeMap (ô vector, © OpenMapTiles, dữ liệu © OpenStreetMap), tải trước dọc cả tuyến và giữ trên máy; máy chủ lỗi thì dùng Overpass như cũ.
- Rời tuyến: biết sau khoảng 3 lần GPS (trước đây phải lệch 60 m trong 4 giây), hỏi đường từ điểm phía trước xe, đi ngược chiều thì báo quay đầu.
- Vừa lỡ chỗ rẽ mà Apple Maps bắt quay đầu, hoặc Apple Maps không trả lời được: hỏi thêm Valhalla (OpenStreetMap, máy chủ công cộng của FOSSGIS, chỉ gọi khi cần) vì nó nhận được hướng xe đang chạy.
- Tới nơi 45 giây thì tự dừng dẫn đường (GPS không chạy ngầm).
- Dev mode: chỉnh "Bù trễ GPS" (mặc định 0,25 giây).
- Kiểm tra logic không cần Mac: `bash Tests/nav3/run.sh` (đặt `SWIFTC=` nếu swiftc không nằm trong PATH).

## Bản 0.17.0: tránh đường cấm xe máy

- Cài đặt → Tuyến đường → **Tránh đường cấm xe máy** (mặc định BẬT). Tuyến tính theo XE MÁY trên dữ liệu OpenStreetMap (Valhalla, kiểu tính `motorcycle`): không đi đường trên cao, làn / đường chỉ dành cho ô tô, cao tốc. Trước đó tuyến là của Apple Maps, mà MapKit chỉ tính đường cho ô tô nên không tránh được loại đường này.
- Đường cao tốc chưa ghi biển cấm xe máy trên bản đồ thì máy chủ vẫn cho đi, nên app tự xem lại: tuyến còn đoạn cao tốc thì hỏi lại và bắt tránh các điểm trên đoạn đó (`exclude_locations`, tối đa 3 lần hỏi).
- Apple Maps được hỏi cùng lúc làm phương án dự phòng. Máy chủ OpenStreetMap không trả lời thì đi tạm đường của Apple Maps (có báo trên màn hình), đang chạy thì 25 giây hỏi lại một lần (tối đa 8 lần), được thì tự đổi sang.
- Máy chủ là máy công cộng của FOSSGIS: tối đa 1 câu hỏi mỗi giây (app tự giãn), chỉ hợp dùng cá nhân. Đưa app cho nhiều người dùng thì phải có máy chủ riêng.
- Đường nào trên OpenStreetMap chưa ghi `motorcycle=no` thì app không biết là cấm.
- Kiểm tra: `Tests/nav3` (1008 mục); `Tests/nav3/live.swift` hỏi máy chủ thật với 7 tuyến ở Hà Nội / TP.HCM, thử cả lúc đang chạy (gửi kèm hướng xe).
