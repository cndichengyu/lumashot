import AppKit
import ChengYingCore
import SwiftUI
import UniformTypeIdentifiers

private final class BackgroundInspectorLocalState: ObservableObject {
    @Published var showAllGradients = true
    @Published var selectedPresetID: UUID?
    @Published var showingNewPresetPrompt = false
    @Published var newPresetName = ""
}

/// Native macOS 26 / 27 trailing inspector for the Background & Wallpaper panel,
/// using grouped sections, concentric swatches, and soft scroll-edge feathering.
struct BackgroundInspectorView: View {
    @Binding var config: BackgroundConfiguration
    @ObservedObject var settingsStore: SettingsStore

    @StateObject private var local = BackgroundInspectorLocalState()

    var body: some View {
        Form {
            Section("背景预设") {
                HStack(spacing: 6) {
                    Menu {
                        ForEach(settingsStore.settings.backgroundPresets) { preset in
                            Button(preset.name) {
                                local.selectedPresetID = preset.id
                                config = preset.configuration
                                config.enabled = true
                            }
                        }
                    } label: {
                        HStack {
                            Text(currentPresetName)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                    }
                    .menuStyle(.borderlessButton)

                    Button {
                        if let id = local.selectedPresetID {
                            settingsStore.deleteBackgroundPreset(id: id)
                            local.selectedPresetID = nil
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .controlSize(.small)
                    .disabled(local.selectedPresetID == nil)
                    .help("删除当前预设")

                    Button {
                        local.newPresetName = "品牌预设"
                        local.showingNewPresetPrompt = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .controlSize(.small)
                    .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))
                    .help("将当前样式保存为预设")
                }

                Button {
                    config.enabled = false
                    config.kind = .none
                    local.selectedPresetID = nil
                } label: {
                    Text("无背景")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.small)
                .liquidGlassButton(prominent: !config.enabled || config.kind == .none)
            }

            Section {
                let list = local.showAllGradients ? BackgroundCatalog.gradients : Array(BackgroundCatalog.gradients.prefix(10))
                let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)
                LazyVGrid(columns: cols, spacing: 6) {
                    ForEach(list) { grad in
                        let isSelected = config.enabled && config.kind == .gradient && config.gradientID == grad.id
                        Button {
                            config.enabled = true
                            config.kind = .gradient
                            config.gradientID = grad.id
                        } label: {
                            LinearGradient(
                                colors: grad.colors.map(\.swiftUIColor),
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            .frame(height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(isSelected ? Color(hex: "#2563EB") : Color.primary.opacity(0.12), lineWidth: isSelected ? 2.5 : 0.7)
                            )
                        }
                        .buttonStyle(.plain)
                        .help(grad.name)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                HStack {
                    Text("渐变")
                    Spacer()
                    Button(local.showAllGradients ? "收起" : "展开全部 (20)") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            local.showAllGradients.toggle()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundColor(Color(hex: "#2563EB"))
                }
            }

            Section("壁纸与磨砂") {
                let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
                LazyVGrid(columns: cols, spacing: 6) {
                    ForEach(BackgroundCatalog.wallpapers) { wp in
                        let isSelected = config.enabled && config.kind == .wallpaper && config.wallpaperID == wp.id
                        Button {
                            config.enabled = true
                            config.kind = .wallpaper
                            config.wallpaperID = wp.id
                        } label: {
                            ZStack {
                                LinearGradient(colors: wp.baseColors.map(\.swiftUIColor), startPoint: .topLeading, endPoint: .bottomTrailing)
                                Circle()
                                    .fill(wp.ribbonColors.first?.swiftUIColor.opacity(0.65) ?? .clear)
                                    .blur(radius: 8)
                                    .offset(x: 8, y: 6)
                            }
                            .frame(height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(isSelected ? Color(hex: "#2563EB") : Color.primary.opacity(0.12), lineWidth: isSelected ? 2.5 : 0.7)
                            )
                        }
                        .buttonStyle(.plain)
                        .help(wp.name)
                    }

                    Button {
                        chooseCustomBackgroundImage()
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(
                                    config.kind == .customImage ? Color(hex: "#2563EB") : Color.secondary.opacity(0.45),
                                    style: StrokeStyle(lineWidth: 1.4, dash: [4, 3])
                                )
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                        .frame(height: 32)
                    }
                    .buttonStyle(.plain)
                    .help("上传自定义背景图")
                }

                HStack(spacing: 6) {
                    ForEach(BackgroundCatalog.blurredWallpapers) { wp in
                        let isSelected = config.enabled && config.kind == .blurred && config.wallpaperID == wp.id
                        Button {
                            config.enabled = true
                            config.kind = .blurred
                            config.wallpaperID = wp.id
                        } label: {
                            LinearGradient(colors: wp.baseColors.map(\.swiftUIColor), startPoint: .leading, endPoint: .trailing)
                                .blur(radius: 3)
                                .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(isSelected ? Color(hex: "#2563EB") : Color.primary.opacity(0.12), lineWidth: isSelected ? 2.5 : 0.7)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(wp.name)
                    }
                }
            }

            Section("纯色") {
                let cols = Array(repeating: GridItem(.flexible(), spacing: 5), count: 9)
                LazyVGrid(columns: cols, spacing: 6) {
                    ForEach(CodableColor.backgroundPlainPalette, id: \.self) { color in
                        let isSelected = config.enabled && config.kind == .solid && config.solidColor == color
                        Button {
                            config.enabled = true
                            config.kind = .solid
                            config.solidColor = color
                        } label: {
                            Circle()
                                .fill(color.swiftUIColor)
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? Color(hex: "#2563EB") : Color.primary.opacity(0.18), lineWidth: isSelected ? 2.5 : 0.8)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section("布局与细节") {
                sliderRow(title: "外边距", value: $config.padding, range: 0...200, display: "\(Int(config.padding))")
                sliderRow(title: "内边距", value: $config.inset, range: 0...60, display: "\(Int(config.inset))")
                Toggle("智能自动平衡", isOn: $config.autoBalance)
                sliderRow(
                    title: "阴影",
                    value: Binding(get: { CGFloat(config.shadowIntensity * 100) }, set: { config.shadowIntensity = Double($0 / 100.0) }),
                    range: 0...100,
                    display: "\(Int(round(config.shadowIntensity * 100)))"
                )
                sliderRow(title: "圆角", value: $config.cornerRadius, range: 0...48, display: "\(Int(config.cornerRadius))")

                Picker("画布比例", selection: $config.aspectRatio) {
                    ForEach(AspectRatioPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                LabeledContent("对齐方式") {
                    let alignCols = Array(repeating: GridItem(.fixed(22), spacing: 4), count: 3)
                    LazyVGrid(columns: alignCols, spacing: 4) {
                        ForEach(BackgroundAlignment.allCases) { align in
                            Button {
                                config.alignment = align
                            } label: {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(config.alignment == align ? Color(hex: "#2563EB") : Color.primary.opacity(0.09))
                                    .frame(width: 22, height: 18)
                                    .overlay(
                                        Circle()
                                            .fill(config.alignment == align ? Color.white : Color.secondary.opacity(0.6))
                                            .frame(width: 4, height: 4)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .liquidScrollEdgeSoft()
        .alert("保存背景预设", isPresented: $local.showingNewPresetPrompt) {
            TextField("预设名称（如：品牌预设）", text: $local.newPresetName)
            Button("保存") {
                settingsStore.saveBackgroundPreset(name: local.newPresetName, configuration: config)
                local.newPresetName = ""
            }
            Button("取消", role: .cancel) { local.newPresetName = "" }
        }
    }

    private var currentPresetName: String {
        if let id = local.selectedPresetID,
           let preset = settingsStore.settings.backgroundPresets.first(where: { $0.id == id }) {
            return preset.name
        }
        return "选择预设"
    }

    private func sliderRow(title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>, display: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12))
                Spacer()
                Text(display)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            Slider(value: value, in: range)
                .controlSize(.small)
                .tint(Color(hex: "#2563EB"))
        }
    }

    private func chooseCustomBackgroundImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            let customDir = settingsStore.storageDirectory.appendingPathComponent("CustomWallpapers", isDirectory: true)
            try? FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
            let dest = customDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
                config.customImagePath = dest.path
            } else {
                config.customImagePath = url.path
            }
            config.enabled = true
            config.kind = .customImage
        }
    }
}
