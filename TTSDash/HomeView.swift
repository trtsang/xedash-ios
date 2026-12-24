import SwiftUI
import UIKit

enum Route: Hashable {
    case nav, connect, settings, dev, music, wallpaper
}

/// Man hinh chinh: logo (bam 10 lan de mo Dev mode), trang thai ket noi, menu chuc nang.
struct HomeView: View {
    @AppStorage("appLang") private var appLang = "vi"   // doc de giao dien dung lai khi doi ngon ngu
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var wifi: WifiLink
    @EnvironmentObject var nav: Navigator
    @ObservedObject private var dev = DevSettings.shared
    @State private var path: [Route] = []
    @State private var taps = 0
    @State private var lastTap = Date.distantPast
    @State private var toast = ""
    @State private var showNeedBoard = false

    private var boardLinked: Bool { ble.link == .ready || wifi.isReady }
    private var canNavigate: Bool { boardLinked || dev.trial }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    statusCard
                    if nav.isNavigating { navigatingCard }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        tile("Dẫn đường", "location.fill", .blue, enabled: canNavigate) {
                            if canNavigate { path.append(.nav) } else { showNeedBoard = true }
                        }
                        tile("Kết nối board", "dot.radiowaves.left.and.right", .green) { path.append(.connect) }
                        tile("Cài đặt", "gearshape.fill", .gray) { path.append(.settings) }
                        tile("Tin nhắn & nhạc", "bell.badge.fill", .orange, badge: musicBadge) { path.append(.music) }
                        tile("Ảnh nền", "photo.fill", .pink, badge: wallBadge) { path.append(.wallpaper) }
                        if dev.unlocked {
                            tile("Dev mode", "hammer.fill", .purple) { path.append(.dev) }
                        }
                    }
                    .padding(.horizontal, 16)
                    Text("Phiên bản \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
                        .font(.caption2).foregroundStyle(.secondary).padding(.top, 8)
                }
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarHidden(true)
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .nav: ContentView()
                case .connect: ConnectView()
                case .settings: SettingsView()
                case .dev: DevView()
                case .music: MusicMessagesView()
                case .wallpaper: WallpaperView()
                }
            }
            .overlay(alignment: .top) {
                if !toast.isEmpty {
                    Text(toast)
                        .font(.footnote.bold())
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThickMaterial, in: Capsule())
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .alert("Chưa kết nối board", isPresented: $showNeedBoard) {
                Button("Kết nối ngay") { path.append(.connect) }
                Button("Để sau", role: .cancel) {}
            } message: {
                Text("Hãy kết nối với board TTS Dash trước khi dùng chức năng dẫn đường.")
            }
        }
    }

    // MARK: Thanh phan

    private var header: some View {
        ZStack {
            Color.black
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 150)
                .padding(.vertical, 28)
                .contentShape(Rectangle())
                .onTapGesture { logoTapped() }
        }
        .frame(maxWidth: .infinity)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
    }

    private var statusCard: some View {
        HStack(spacing: 12) {
            Circle().fill(statusColor).frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle).font(.headline)
                Text(statusDetail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !boardLinked {
                Button("Kết nối") { path.append(.connect) }
                    .buttonStyle(.borderedProminent).tint(.red).controlSize(.small)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 16)
    }

    private var navigatingCard: some View {
        Button { path.append(.nav) } label: {
            HStack {
                Image(systemName: "location.north.fill")
                VStack(alignment: .leading) {
                    Text("Đang dẫn đường").font(.headline)
                    Text(nav.destination?.name ?? "").font(.caption).lineLimit(1)
                }
                Spacer()
                Text("Quay lại bản đồ").font(.footnote.bold())
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(Color.blue, in: RoundedRectangle(cornerRadius: 16))
        }
        .padding(.horizontal, 16)
    }

    private func tile(_ title: String, _ icon: String, _ color: Color, enabled: Bool = true,
                      badge: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 14))
                Text(L(title)).font(.headline).foregroundStyle(.primary)
                if let b = badge {
                    Text(L(b)).font(.caption2.bold()).foregroundStyle(.secondary)
                } else {
                    Text(" ").font(.caption2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .disabled(!enabled && badge != nil)
    }

    /// Dong phu duoi o "Anh nen": trang thai do board bao (firmware v0.26+).
    private var wallBadge: String? {
        if ble.link != .ready { return "Cần kết nối board" }
        guard ble.wall.known else { return "Cần firmware v0.26" }
        if !ble.wall.supported { return "Cần nạp lại bằng USB" }
        return ble.wall.hasImage ? "Đang dùng ảnh riêng" : "Chưa đặt ảnh"
    }

    /// Dong phu duoi o "Tin nhan & nhac": nhac / tin nhan di thang iPhone -> board, app chi doc co trang thai board bao (firmware v0.20+).
    private var musicBadge: String? {
        if ble.link != .ready { return "Cần kết nối board" }
        guard ble.flagsKnown else { return nil }
        let f = ble.boardFlags
        if f.amsReady && f.ancsReady { return "Sẵn sàng" }
        if f.amsReady { return "Nhạc sẵn sàng" }
        if f.encFailed { return "Ghép đôi lỗi" }
        return "Chưa sẵn sàng"
    }

    private var statusColor: Color {
        if boardLinked { return .green }
        if dev.trial { return .orange }
        return .red
    }

    private var statusTitle: String {
        if wifi.isReady { return L("Đã kết nối PC giả lập (Wi-Fi)") }
        if ble.link == .ready { return Lf("Đã kết nối %@", ble.boardName) }
        if dev.trial { return L("Chế độ dùng thử") }
        return L("Chưa kết nối board")
    }

    private var statusDetail: String {
        if boardLinked { return L("Sẵn sàng dẫn đường") }
        if dev.trial { return L("Không có board, dữ liệu chỉ ghi vào nhật ký") }
        switch ble.link {
        case .scanning: return L("Đang tìm board gần đây...")
        case .connecting, .discovering, .authenticating:
            let st = ble.step.isEmpty ? L("Đang kết nối...") : ble.step
            return ble.info.isEmpty ? st : st + " · " + ble.info
        case .wrongPassword: return L("Sai mật khẩu kết nối")
        default: return ble.info.isEmpty ? L("Bật nguồn board rồi bấm Kết nối") : ble.info
        }
    }

    private func logoTapped() {
        let now = Date()
        taps = now.timeIntervalSince(lastTap) < 2.0 ? taps + 1 : 1
        lastTap = now
        if taps >= 10 {
            taps = 0
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            if !dev.unlocked {
                dev.unlocked = true
                AppLog.shared.add("APP", "Đã bật Dev mode")
                showToast(L("Đã bật Dev mode"))
            }
            path.append(.dev)
        } else if taps >= 5 && !dev.unlocked {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showToast(Lf("Còn %lld lần nữa để bật Dev mode", 10 - taps))
        }
    }

    private func showToast(_ t: String) {
        withAnimation { toast = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation { if toast == t { toast = "" } }
        }
    }
}
