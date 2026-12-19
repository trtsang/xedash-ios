import SwiftUI

/// Xem nhat ky app (Dev mode): tu cuon, sao chep, chia se, xoa.
struct LogView: View {
    @ObservedObject private var log = AppLog.shared
    @State private var autoScroll = true
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(log.entries) { e in
                            Text(log.line(e))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(color(for: e.tag))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .id(e.id)
                        }
                        if log.entries.isEmpty {
                            Text("Chưa có nhật ký.").foregroundStyle(.secondary).padding(.top, 20)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: log.entries.count) { _, _ in
                    guard autoScroll, let last = log.entries.last else { return }
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
            Divider()
            HStack(spacing: 14) {
                Toggle("Tự cuộn", isOn: $autoScroll).labelsHidden()
                Text("Tự cuộn").font(.footnote)
                Spacer()
                Button(copied ? "Đã chép" : "Sao chép") {
                    UIPasteboard.general.string = log.fullText
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
                ShareLink(item: log.fullText) { Image(systemName: "square.and.arrow.up") }
                Button("Xóa", role: .destructive) { log.clear() }
            }
            .padding(10)
        }
        .navigationTitle("Nhật ký (\(log.entries.count))")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func color(for tag: String) -> Color {
        switch tag {
        case "LOI": return .red
        case "BLE", "WIFI": return .blue
        case "TUYEN", "NAV": return .green
        case "DUONG": return .orange
        default: return .primary
        }
    }
}
