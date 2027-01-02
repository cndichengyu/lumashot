import AppKit
import ChengYingCore
import SwiftUI

public struct CaptureHistoryCallbacks {
    public var onRestore: (CaptureItem) -> Void
    public var onCopy: (CaptureItem) -> Void
    public var onAnnotate: (CaptureItem) -> Void
    public var onPin: (CaptureItem) -> Void
    public var onCloudUpload: (CaptureItem) -> Void
    public var onDelete: (UUID) -> Void
}

/// First-party macOS 26 / 27 Photos & Quick Look style Capture History gallery window:
/// - Hosted via `NSHostingController` (`toolbarStyle = .unified`) with segmented filter picker
///   and native `.searchable` right inside Apple's Liquid Glass toolbar.
/// - Spacious concentric thumbnail cards with soft scroll edge feathering and floating bottom glass dock.
@MainActor
public final class CaptureHistoryWindowController {
    private var panel: NSWindow?
    private var closeObserver: WindowCloseObserver?

    public init() {}

    public func show(historyStore: CaptureHistoryStore, callbacks: CaptureHistoryCallbacks) {
        if let existing = panel {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let root = CaptureHistoryView(
            historyStore: historyStore,
            callbacks: callbacks,
            onClose: { [weak self] in self?.panel?.close() }
        )

        let win = LiquidGlassHosting.makeNativeWindow(
            rootView: root,
            title: "捕获历史",
            size: NSSize(width: 980, height: 390),
            minSize: NSSize(width: 720, height: 320),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            toolbarStyle: .unified
        )

        let observer = WindowCloseObserver { [weak self] in
            self?.panel = nil
            self?.closeObserver = nil
            BoundedThumbnailCache.shared.purge()
            RenderMemoryPool.purgeCaches()
        }
        win.delegate = observer
        self.closeObserver = observer
        self.panel = win

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private final class CaptureHistoryLocalState: ObservableObject {
    @Published var filter: HistoryFilter = .all
    @Published var searchQuery: String = ""
    @Published var selectedID: UUID?
}

private struct CaptureHistoryView: View {
    @ObservedObject var historyStore: CaptureHistoryStore
    let callbacks: CaptureHistoryCallbacks
    let onClose: () -> Void

    @StateObject private var local = CaptureHistoryLocalState()

    private var filteredItems: [CaptureItem] {
        historyStore.filtered(by: local.filter, searchQuery: local.searchQuery)
    }

    private var selectedItem: CaptureItem? {
        if let id = local.selectedID {
            return filteredItems.first(where: { $0.id == id }) ?? filteredItems.first
        }
        return filteredItems.first
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if filteredItems.isEmpty {
                ContentUnavailableView(
                    "暂无捕获记录",
                    systemImage: "photo.stack",
                    description: Text("截图、长截图、录屏或 GIF 会自动保存在这里以便随时恢复。")
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 16) {
                        ForEach(filteredItems) { item in
                            let isSelected = selectedItem?.id == item.id
                            historyCard(item: item, isSelected: isSelected)
                                .onTapGesture {
                                    withAnimation(.spring(duration: 0.2)) {
                                        local.selectedID = item.id
                                    }
                                }
                                .onTapGesture(count: 2) { callbacks.onRestore(item) }
                                .contextMenu {
                                    Button("恢复到浮层") { callbacks.onRestore(item) }
                                    Button("复制") { callbacks.onCopy(item) }
                                    Button(item.kind == .video ? "在演播室中编辑" : "标注编辑") { callbacks.onAnnotate(item) }
                                    if item.kind == .screenshot {
                                        Button("置顶贴图") { callbacks.onPin(item) }
                                    }
                                    Button("上传至云端") { callbacks.onCloudUpload(item) }
                                    Button("在访达中显示") {
                                        NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
                                    }
                                    Divider()
                                    Button("删除", role: .destructive) { callbacks.onDelete(item.id) }
                                }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
                    .padding(.bottom, 76)
                }
                .liquidScrollEdgeSoft()
            }

            // Floating Concentric Liquid Glass Action Dock
            if let item = selectedItem {
                LiquidGlassContainer(spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                            Text("\(item.dimensionsLabel) · \(item.formattedFileSize)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: 260, alignment: .leading)

                        Divider().frame(height: 22)

                        Button {
                            callbacks.onCopy(item)
                        } label: {
                            Label("复制", systemImage: "doc.on.doc")
                        }
                        .controlSize(.small)
                        .liquidGlassButton()

                        Button {
                            callbacks.onAnnotate(item)
                            onClose()
                        } label: {
                            Label(item.kind == .video ? "演播室" : "标注", systemImage: item.kind == .video ? "film" : "pencil")
                        }
                        .controlSize(.small)
                        .liquidGlassButton()

                        if item.kind == .screenshot {
                            Button {
                                callbacks.onPin(item)
                            } label: {
                                Label("置顶", systemImage: "pin")
                            }
                            .controlSize(.small)
                            .liquidGlassButton()
                        }

                        Button {
                            callbacks.onRestore(item)
                            onClose()
                        } label: {
                            Label("恢复到浮层", systemImage: "arrow.uturn.backward")
                        }
                        .controlSize(.small)
                        .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .liquidGlassSurface(in: Capsule(), interactive: true)
                    .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
                }
                .padding(.bottom, 14)
            }
        }
        .navigationTitle("捕获历史")
        .searchable(text: $local.searchQuery, prompt: "搜索标题或 OCR 文本")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("筛选", selection: $local.filter) {
                    ForEach(HistoryFilter.allCases) { f in
                        Text(f.displayName).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
            }
        }
    }

    private func historyCard(item: CaptureItem, isSelected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                if let thumbPath = item.thumbnailPath,
                   let img = BoundedThumbnailCache.shared.thumbnail(forPath: thumbPath, maxPixelSize: 440) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 232, height: 148)
                        .clipped()
                } else {
                    Color.primary.opacity(0.06)
                        .frame(width: 232, height: 148)
                        .overlay(Image(systemName: "photo").foregroundColor(.secondary.opacity(0.4)))
                }

                // Liquid Glass media kind pill
                HStack(spacing: 4) {
                    Image(systemName: item.kind == .video ? "video.fill" : (item.kind == .gif ? "sparkles" : "camera.fill"))
                        .font(.system(size: 9))
                    Text(item.formattedDuration ?? item.kind.displayName)
                        .font(.system(size: 10, weight: .semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .liquidGlassSurface(in: Capsule(), clear: true)
                .padding(8)
            }
            .concentricClip(fallbackRadius: 14)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Color(hex: "#2563EB") : Color.primary.opacity(0.12), lineWidth: isSelected ? 3 : 1)
            )
            .shadow(color: isSelected ? Color(hex: "#2563EB").opacity(0.32) : .black.opacity(0.12), radius: isSelected ? 12 : 6, y: 4)

            HStack {
                Text(item.createdAt, style: .relative)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Spacer()
                if item.cloudURL != nil {
                    Image(systemName: "icloud.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(hex: "#2563EB"))
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(width: 232)
    }
}
