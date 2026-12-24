import SwiftUI
import PhotosUI
import ImageIO
import UIKit

// MARK: - Luu anh nen da gui (de hien "anh dang dung tren board")

/// Board khong gui lai anh nen cho dien thoai, nen app giu ban JPEG vua gui thanh cong. Chi dung de xem truoc;
/// chi tin khi dung luong khop voi so byte board bao (WallState.bytes).
enum WallStore {
    private static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("wallpaper_sent.jpg")
    }

    static func save(_ d: Data) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: url, options: .atomic)
    }

    static func load() -> Data? {
        try? Data(contentsOf: url)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}

// MARK: - Tinh khung cat (anh nguon -> khung 480x272 cua man hinh board)

/// Khung cat tinh theo diem anh cua man hinh board (480 x 272). Phong 1 = anh vua phu kin khung; do dich (ox, oy) tinh theo diem khung.
struct CropMath {
    let iw: CGFloat
    let ih: CGFloat

    static let frameW: CGFloat = 480
    static let frameH: CGFloat = 272
    static let maxZoom: CGFloat = 5

    /// Ty le phong de anh vua phu kin khung o muc phong 1.
    var s0: CGFloat { max(CropMath.frameW / max(iw, 1), CropMath.frameH / max(ih, 1)) }

    /// Gioi han do dich de anh luon phu kin khung.
    func clamp(_ o: CGSize, zoom z: CGFloat) -> CGSize {
        let mx = max(0, (iw * s0 * z - CropMath.frameW) / 2)
        let my = max(0, (ih * s0 * z - CropMath.frameH) / 2)
        return CGSize(width: min(mx, max(-mx, o.width)), height: min(my, max(-my, o.height)))
    }

    /// Vung cua anh nguon (diem anh nguon) dang nam trong khung.
    func cropRect(zoom z: CGFloat, offset o: CGSize) -> CGRect {
        let k = s0 * z
        let cw = CropMath.frameW / k
        let ch = CropMath.frameH / k
        let cx = iw / 2 - o.width / k
        let cy = ih / 2 - o.height / k
        return CGRect(x: cx - cw / 2, y: cy - ch / 2, width: cw, height: ch)
    }
}

// MARK: - Man hinh chon / gui anh nen

/// Chon anh tu dien thoai, keo / phong de chon khung, chinh do toi, gui len board lam anh nen (phia sau cac o so lieu).
struct WallpaperView: View {
    @EnvironmentObject var ble: BLEManager
    @State private var pick: PhotosPickerItem?
    @State private var source: UIImage?
    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dimLocal: Double = 50
    @State private var loading = false
    @State private var message = ""
    @State private var confirmRemove = false

    private var connected: Bool { ble.link == .ready }

    private var uploading: Bool {
        switch ble.wallUpload {
        case .sending, .saving: return true
        default: return false
        }
    }

    private var canSend: Bool {
        source != nil && connected && ble.wall.known && ble.wall.supported && !uploading
    }

    private var canRemove: Bool {
        connected && ble.wall.known && ble.wall.supported && ble.wall.hasImage && !uploading
    }

    /// Mau nen cua giao dien board (dung de xem truoc do toi: anh duoc pha dan ve mau nay).
    private var boardBg: Color {
        ble.boardTheme == 1 ? Color(red: 0xF2 / 255.0, green: 0xF4 / 255.0, blue: 0xF7 / 255.0)
                            : Color(red: 0x0B / 255.0, green: 0x0E / 255.0, blue: 0x13 / 255.0)
    }

    private var boardPanel: Color {
        ble.boardTheme == 1 ? Color.white : Color(red: 0x16 / 255.0, green: 0x1B / 255.0, blue: 0x22 / 255.0)
    }

    /// Anh app da gui thanh cong, chi tin neu dung luong khop voi board.
    private var storedImage: UIImage? {
        guard ble.wall.hasImage, let d = WallStore.load(), d.count == ble.wall.bytes else { return nil }
        return UIImage(data: d)
    }

    var body: some View {
        Form {
            Section {
                previewArea
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(Color.clear)
            } footer: {
                Text("Kéo để dời ảnh, chụm hai ngón để phóng to / thu nhỏ. Thanh tab dưới cùng của board che mất khoảng 13% chiều cao ảnh (phần xám trong khung).")
            }

            Section {
                PhotosPicker(selection: $pick, matching: .images) {
                    Label("Chọn ảnh từ điện thoại", systemImage: "photo.on.rectangle")
                }
                if loading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Đang mở ảnh...").foregroundStyle(.secondary)
                    }
                }
                if source != nil {
                    Button {
                        zoom = 1
                        offset = .zero
                    } label: {
                        Label("Đặt lại khung cắt", systemImage: "arrow.counterclockwise")
                    }
                }
            }

            Section {
                HStack {
                    Text("Độ tối")
                    Spacer()
                    Text(verbatim: "\(Int(dimLocal))%").foregroundStyle(.secondary)
                }
                Slider(value: $dimLocal, in: 0...90, step: 5)
                    .disabled(uploading)
            } header: {
                Text("Độ tối ảnh nền")
            } footer: {
                Text("Ảnh được pha dần về màu nền của giao diện. Càng tối thì chữ và số trên board càng dễ đọc. Thay đổi áp dụng ngay trên board.")
            }

            Section {
                statusRow
                Button {
                    send()
                } label: {
                    Label("Gửi lên board làm ảnh nền", systemImage: "square.and.arrow.up")
                }
                .disabled(!canSend)
                uploadRow
                Button(role: .destructive) {
                    confirmRemove = true
                } label: {
                    Label("Xóa ảnh nền trên board", systemImage: "trash")
                }
                .disabled(!canRemove)
            } header: {
                Text("Board")
            } footer: {
                Text("Ảnh được cắt đúng 480×272, nén JPEG rồi gửi qua Bluetooth (vài giây), board lưu vào bộ nhớ nên tắt nguồn vẫn còn. Cần firmware v0.26 trở lên.")
            }
        }
        .navigationTitle("Ảnh nền màn hình")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { dimLocal = Double(ble.wall.dim) }
        .onChange(of: pick) { _, item in
            load(item)
        }
        .onChange(of: dimLocal) { _, v in
            if connected && ble.wall.known && ble.wall.supported && Int(v) != ble.wall.dim {
                ble.setWallDim(Int(v))
            }
        }
        .onChange(of: ble.wall.dim) { _, d in
            if abs(Double(d) - dimLocal) >= 1 { dimLocal = Double(d) }
        }
        .confirmationDialog("Xóa ảnh nền trên board?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Xóa ảnh nền", role: .destructive) { ble.removeWall() }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Board quay về giao diện nền đặc như trước.")
        }
    }

    // MARK: Xem truoc

    @ViewBuilder
    private var previewArea: some View {
        if let img = source {
            CropPreview(image: img, zoom: $zoom, offset: $offset, dim: dimLocal, bg: boardBg, panel: boardPanel)
        } else if let st = storedImage {
            VStack(spacing: 6) {
                StaticPreview(image: st, dim: dimLocal, bg: boardBg, panel: boardPanel)
                Text("Ảnh đang dùng trên board").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground))
            VStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text("Chọn một ảnh để xem trước")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(CropMath.frameW / CropMath.frameH, contentMode: .fit)
    }

    // MARK: Trang thai / tien trinh

    private var statusRow: some View {
        let t = statusText
        return Text(verbatim: t.0).font(.footnote).foregroundStyle(t.1)
    }

    private var statusText: (String, Color) {
        if !message.isEmpty { return (message, .red) }
        if !connected { return (L("Chưa kết nối board. Hãy kết nối rồi quay lại đây."), .secondary) }
        if !ble.wall.known { return (L("Board chưa báo hỗ trợ ảnh nền: cần nạp firmware v0.26 trở lên."), .orange) }
        if !ble.wall.supported { return (L("Board chưa có vùng nhớ ảnh nền: cần nạp đầy đủ firmware bằng USB một lần."), .orange) }
        if ble.wall.hasImage { return (Lf("Board đang dùng ảnh nền riêng (%lld KB).", (ble.wall.bytes + 512) / 1024), .green) }
        return (L("Board chưa có ảnh nền."), .secondary)
    }

    @ViewBuilder
    private var uploadRow: some View {
        switch ble.wallUpload {
        case .idle:
            EmptyView()
        case .sending(let f):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: f)
                Text(verbatim: Lf("Đang gửi ảnh... %lld%%", Int(f * 100))).font(.footnote).foregroundStyle(.secondary)
            }
        case .saving:
            HStack(spacing: 8) {
                ProgressView()
                Text("Board đang lưu ảnh...").font(.footnote).foregroundStyle(.secondary)
            }
        case .done:
            Label("Đã lưu, board đang hiện ảnh nền.", systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.green)
        case .removed:
            Label("Đã xóa ảnh nền trên board.", systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.green)
        case .failed(let why):
            Label {
                Text(verbatim: why)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.footnote)
            .foregroundStyle(.red)
        }
    }

    // MARK: Chon anh / gui

    private func load(_ item: PhotosPickerItem?) {
        guard let item = item else { return }
        loading = true
        message = ""
        ble.wallClearStatus()
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            let img: UIImage? = data.flatMap { WallpaperView.downsample($0, maxSide: 2048) }
            await MainActor.run {
                loading = false
                if let img = img {
                    source = img
                    zoom = 1
                    offset = .zero
                } else {
                    message = L("Không đọc được ảnh này. Hãy chọn ảnh khác.")
                }
            }
        }
    }

    private func send() {
        guard let img = source, let cg = img.cgImage else { return }
        message = ""
        let math = CropMath(iw: CGFloat(cg.width), ih: CGFloat(cg.height))
        let rect = math.cropRect(zoom: zoom, offset: math.clamp(offset, zoom: zoom))
        let limit = min(ble.wall.maxJpeg - 2048, 110_000)
        guard let jpeg = WallpaperView.renderJPEG(from: img, crop: rect, maxBytes: limit) else {
            message = L("Không nén được ảnh nhỏ hơn giới hạn của board. Hãy chọn ảnh khác.")
            return
        }
        if !ble.sendWall(jpeg: jpeg) {
            message = L("Chưa gửi được: mất kết nối hoặc board chưa sẵn sàng. Thử lại sau vài giây.")
        }
    }

    // MARK: Xu ly anh

    /// Doc anh, xoay dung chieu (EXIF) va thu nho de canh dai <= maxSide diem anh (khong nap anh goc 12 MP vao RAM).
    static func downsample(_ data: Data, maxSide: Int) -> UIImage? {
        let srcOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, srcOpts as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Cat vung `crop` (diem anh nguon), ve vao khung 480x272 (sRGB) va nen JPEG baseline; ha chat luong cho toi khi <= maxBytes.
    static func renderJPEG(from img: UIImage, crop: CGRect, maxBytes: Int) -> Data? {
        guard let cg = img.cgImage else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        let r = crop.intersection(bounds).integral
        guard r.width >= 8, r.height >= 8, let part = cg.cropping(to: r) else { return nil }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        fmt.preferredRange = .standard   // sRGB (board khong doc ICC)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: CropMath.frameW, height: CropMath.frameH), format: fmt)
        let out = renderer.image { ctx in
            ctx.cgContext.interpolationQuality = .high
            UIImage(cgImage: part).draw(in: CGRect(x: 0, y: 0, width: CropMath.frameW, height: CropMath.frameH))
        }
        let qualities: [CGFloat] = [0.9, 0.82, 0.74, 0.66, 0.58, 0.5, 0.42, 0.34, 0.26]
        for q in qualities {
            if let d = out.jpegData(compressionQuality: q), d.count <= maxBytes { return d }
        }
        return nil
    }
}

// MARK: - Khung xem truoc co keo / phong

/// Mo phong man hinh board: anh (da cat theo khung), lop pha toi, thanh tab o day (phan bi che tren board).
private struct CropPreview: View {
    let image: UIImage
    @Binding var zoom: CGFloat
    @Binding var offset: CGSize
    let dim: Double
    let bg: Color
    let panel: Color

    @GestureState private var dragT: CGSize = .zero
    @GestureState private var pinchT: CGFloat = 1

    private var math: CropMath {
        CropMath(iw: CGFloat(image.cgImage?.width ?? 1), ih: CGFloat(image.cgImage?.height ?? 1))
    }

    var body: some View {
        GeometryReader { geo in
            let sc = geo.size.width / CropMath.frameW
            let z = min(CropMath.maxZoom, max(1, zoom * pinchT))
            let live = CGSize(width: offset.width + dragT.width / sc, height: offset.height + dragT.height / sc)
            let off = math.clamp(live, zoom: z)
            let dw = math.iw * math.s0 * z * sc
            let dh = math.ih * math.s0 * z * sc
            let drag = DragGesture()
                .updating($dragT) { v, state, _ in state = v.translation }
                .onEnded { v in
                    let o = CGSize(width: offset.width + v.translation.width / sc, height: offset.height + v.translation.height / sc)
                    offset = math.clamp(o, zoom: zoom)
                }
            let pinch = MagnifyGesture()
                .updating($pinchT) { v, state, _ in state = v.magnification }
                .onEnded { v in
                    let nz = min(CropMath.maxZoom, max(1, zoom * v.magnification))
                    zoom = nz
                    offset = math.clamp(offset, zoom: nz)
                }
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: dw, height: dh)
                    .offset(x: off.width * sc, y: off.height * sc)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .overlay { bg.opacity(dim / 100) }
            .overlay(alignment: .bottom) { TabStrip(panel: panel).frame(height: geo.size.height * 36 / CropMath.frameH) }
            .contentShape(Rectangle())
            .gesture(drag.simultaneously(with: pinch))
        }
        .aspectRatio(CropMath.frameW / CropMath.frameH, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.4), lineWidth: 1))
    }
}

/// Xem truoc anh dang dung tren board (khong keo duoc).
private struct StaticPreview: View {
    let image: UIImage
    let dim: Double
    let bg: Color
    let panel: Color

    var body: some View {
        GeometryReader { geo in
            Image(uiImage: image)
                .resizable()
                .frame(width: geo.size.width, height: geo.size.height)
                .overlay { bg.opacity(dim / 100) }
                .overlay(alignment: .bottom) { TabStrip(panel: panel).frame(height: geo.size.height * 36 / CropMath.frameH) }
        }
        .aspectRatio(CropMath.frameW / CropMath.frameH, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.4), lineWidth: 1))
    }
}

/// Thanh tab cua board (cao 36 / 272 khung), che anh phia sau.
private struct TabStrip: View {
    let panel: Color

    var body: some View {
        ZStack {
            Rectangle().fill(panel)
            HStack(spacing: 18) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule()
                        .fill(Color.secondary.opacity(i == 0 ? 0.9 : 0.45))
                        .frame(width: 34, height: 5)
                }
            }
        }
    }
}
