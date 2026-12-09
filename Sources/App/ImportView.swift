import SwiftUI
import PhotosUI
import UIKit

// MARK: - 耗电排行导入（电池页截图 OCR）

struct ImportView: View {
    @ObservedObject var store: BatteryStore

    @State private var pickerItem: PhotosPickerItem?
    @State private var previewImage: UIImage?
    @State private var isRecognizing = false
    @State private var ascending = false
    @State private var failed = false
    @State private var showClear = false

    private var sortedResults: [BatteryUsageItem] {
        store.items.sorted { ascending ? $0.percent < $1.percent : $0.percent > $1.percent }
    }

    private var lastImportText: String {
        guard let t = store.lastImport else { return "尚未导入" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: t)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    guideCard
                    pickerCard

                    if isRecognizing {
                        recognizingCard
                    }

                    if !sortedResults.isEmpty {
                        resultCard
                    }

                    if store.items.isEmpty && !isRecognizing {
                        EmptyStateBox(
                            systemImage: "doc.text.viewfinder",
                            title: "还没有识别结果",
                            message: "选择一张「设置 → 电池」的截图，\n这里会自动列出各 App 的耗电占比。"
                        )
                        .cardSurface()
                    }
                }
                .padding(.horizontal, Theme.hPad)
                .padding(.vertical, 8)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("耗电导入")
            .navigationBarTitleDisplayMode(.large)
            .onChange(of: pickerItem) { item in
                handlePick(item)
            }
            .alert("没有识别到耗电数据", isPresented: $failed) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("请确认截图来自「设置 → 电池」，并且能看到每个 App 后面的百分比。")
            }
            .confirmationDialog(
                Text("清空耗电数据"),
                isPresented: $showClear,
                titleVisibility: .visible
            ) {
                Button("清空", role: .destructive) {
                    store.clear()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除已保存的 \(store.items.count) 个 App 的耗电记录。")
            }
        }
    }

    // MARK: - 引导

    private var guideCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Text("为什么需要这张截图")
                    .font(.subheadline.weight(.semibold))
            }

            Text("iOS 不允许第三方 App 读取其它 App 的耗电，但系统自己的电池页是允许你看的。把它截图导进来，就能把「软件负载」拆到具体 App。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                step(1, "打开「设置 → 电池」")
                step(2, "等页面加载完，向下滚到「按 App 查看」")
                step(3, "截一张能看清 App 名和百分比的图")
                step(4, "回到这里，选择那张截图")
            }
        }
        .cardSurface()
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(Color.accentColor, in: Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    // MARK: - 选择器

    private var pickerCard: some View {
        VStack(spacing: 14) {
            if let previewImage {
                Image(uiImage: previewImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color(.separator), lineWidth: 0.5)
                    }
            }

            PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                HStack(spacing: 8) {
                    Image(systemName: "photo.badge.plus")
                    Text(previewImage == nil ? "选择电池页截图" : "换一张截图")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .cardSurface()
    }

    // MARK: - 识别中

    private var recognizingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在识别截图…")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .cardSurface(padding: 14)
    }

    // MARK: - 结果

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("App 耗电占比")
                        .font(.headline)
                    Text("\(store.items.count) 个 App · 上次导入 \(lastImportText)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button {
                    ascending.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: ascending ? "arrow.up" : "arrow.down")
                            .font(.system(size: 9, weight: .bold))
                        Text(ascending ? "从小到大" : "从大到小")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.cardPad)
            .padding(.top, Theme.cardPad)
            .padding(.bottom, 12)

            Divider()
                .padding(.horizontal, Theme.cardPad)

            VStack(spacing: 0) {
                ForEach(sortedResults) { item in
                    UsageRow(item: item)
                    if item.id != sortedResults.last?.id {
                        Divider()
                            .padding(.leading, Theme.cardPad)
                    }
                }
            }
            .padding(.horizontal, Theme.cardPad)
            .padding(.vertical, 4)

            HStack {
                Text("来自系统电池页，可作为「软件负载」的内部拆分参考。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(role: .destructive) {
                    showClear = true
                } label: {
                    Text("清空")
                        .font(.caption2)
                }
            }
            .padding(.horizontal, Theme.cardPad)
            .padding(.top, 6)
            .padding(.bottom, Theme.cardPad)
        }
        .cardSurface(padding: 0)
    }

    // MARK: - 选图处理

    private func handlePick(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            isRecognizing = true
            if let data = try? await item.loadTransferable(type: Data.self),
               let img = UIImage(data: data) {
                previewImage = img
                let found = await BatteryOCR.recognize(image: img)
                if found.isEmpty {
                    failed = true
                } else {
                    store.replace(with: found)
                }
            } else {
                failed = true
            }
            isRecognizing = false
        }
    }
}

// MARK: - 单行

struct UsageRow: View {
    let item: BatteryUsageItem

    private var barColor: Color {
        switch item.percent {
        case ..<5: return .gray
        case ..<15: return .green
        case ..<30: return .yellow
        case ..<50: return .orange
        default: return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.name)
                    .font(.subheadline)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "%.0f%%", item.percent))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(barColor)
            }
            ProgressBar(value: item.percent / 100.0, color: barColor)
        }
        .padding(.vertical, 10)
    }
}
