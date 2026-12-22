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
