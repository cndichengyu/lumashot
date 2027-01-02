import ChengYingCore
import SwiftUI

/// Concentric floating Liquid Glass Multi-track Studio Timeline Dock:
/// - Time ruler (`00:00`, `00:05`, ...)
/// - Draggable glowing red vertical playhead
/// - Smart Zoom Track with interactive `缩放 150%` / `缩放 300%` glass segment pills
/// - Video Frame Strip with real thumbnails, trim handles, and `✂` cut badges
struct StudioTimelineView: View {
    @Binding var project: StudioProject
    @Binding var currentTime: TimeInterval
    @Binding var selectedZoomID: UUID?
    let thumbnails: [NSImage]
    let totalDuration: TimeInterval
    let onSeek: (TimeInterval) -> Void
    let onAutoSmartZooms: () -> Void
    let onAddZoomAtPlayhead: () -> Void
    let onAddCutAtPlayhead: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            // Timeline quick action bar
            LiquidGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        onAddZoomAtPlayhead()
                    } label: {
                        Label("添加缩放", systemImage: "plus.magnifyingglass")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .controlSize(.small)
                    .liquidGlassButton()

                    Button {
                        onAutoSmartZooms()
                    } label: {
                        Label("智能自动缩放", systemImage: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .controlSize(.small)
                    .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))

                    Button {
                        onAddCutAtPlayhead()
                    } label: {
                        Label("剪除 2 秒", systemImage: "scissors")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .controlSize(.small)
                    .liquidGlassButton()

                    if let selID = selectedZoomID, let idx = project.zoomSegments.firstIndex(where: { $0.id == selID }) {
                        Divider().frame(height: 16)
                        HStack(spacing: 6) {
                            Text("缩放:")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Slider(value: $project.zoomSegments[idx].scale, in: 1.25...3.5, step: 0.25)
                                .frame(width: 90)
                                .tint(Color(hex: "#2563EB"))
                            Text("\(Int(round(project.zoomSegments[idx].scale * 100)))%")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            Button {
                                project.zoomSegments.remove(at: idx)
                                selectedZoomID = nil
                            } label: {
                                Image(systemName: "trash").font(.system(size: 11)).foregroundColor(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Spacer()

                    Text("裁剪区间 \(formatMMSS(project.trimStart)) – \(formatMMSS(project.trimEnd))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }

            // Multi-track canvas with ruler, Zoom track, Video thumbnail strip, and Red Playhead
            GeometryReader { geo in
                let width = max(geo.size.width, 100)
                let dur = max(totalDuration, 0.2)

                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        timeRuler(width: width, duration: dur)

                        // Smart Zoom Track
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                                .frame(width: width, height: 28)

                            ForEach(project.zoomSegments) { seg in
                                let x = CGFloat(seg.startTime / dur) * width
                                let w = max(52, CGFloat((seg.endTime - seg.startTime) / dur) * width)
                                let isSelected = selectedZoomID == seg.id

                                Button {
                                    selectedZoomID = seg.id
                                } label: {
                                    Text(seg.label)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(.white)
                                        .frame(width: w, height: 24)
                                        .liquidGlassSurface(
                                            in: Capsule(),
                                            clear: !isSelected,
                                            interactive: true,
                                            tint: isSelected ? Color(hex: "#2563EB") : Color.white.opacity(0.22)
                                        )
                                }
                                .buttonStyle(.plain)
                                .offset(x: x)
                            }
                        }

                        // Video Frame Strip with Trim overlay & Cut badges
                        ZStack(alignment: .leading) {
                            HStack(spacing: 1) {
                                if thumbnails.isEmpty {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.white.opacity(0.08))
                                } else {
                                    ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, img in
                                        Image(nsImage: img)
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: max(12, width / CGFloat(thumbnails.count)), height: 50)
                                            .clipped()
                                    }
                                }
                            }
                            .frame(width: width, height: 50)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
                            )

                            let trimStartX = CGFloat(project.trimStart / dur) * width
                            let trimEndX = CGFloat(project.trimEnd / dur) * width
                            if trimStartX > 1 {
                                Rectangle()
                                    .fill(Color.black.opacity(0.65))
                                    .frame(width: trimStartX, height: 50)
                            }
                            if width - trimEndX > 1 {
                                Rectangle()
                                    .fill(Color.black.opacity(0.65))
                                    .frame(width: max(0, width - trimEndX), height: 50)
                                    .offset(x: trimEndX)
                            }

                            ForEach(project.cutSegments) { cut in
                                let cx = CGFloat(cut.startTime / dur) * width
                                let cw = max(28, CGFloat((cut.endTime - cut.startTime) / dur) * width)
                                ZStack {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color.black.opacity(0.75))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(Color.red.opacity(0.75), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                                        )
                                    Button {
                                        project.cutSegments.removeAll(where: { $0.id == cut.id })
                                    } label: {
                                        Text("✂ \(Int(round(cut.duration)))s")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.red.opacity(0.82), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .help("点击取消剪除此片段")
                                }
                                .frame(width: cw, height: 50)
                                .offset(x: cx)
                            }

                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color(hex: "#2563EB"), lineWidth: 2)
                                .frame(width: max(12, trimEndX - trimStartX), height: 50)
                                .offset(x: trimStartX)
                                .allowsHitTesting(false)
                        }
                    }

                    // Glowing Red Playhead
                    let playheadX = CGFloat(min(max(currentTime / dur, 0), 1)) * width
                    VStack(spacing: 0) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 10, height: 10)
                            .shadow(color: .red.opacity(0.6), radius: 4)
                        Rectangle()
                            .fill(Color.red)
                            .frame(width: 2, height: 106)
                    }
                    .position(x: playheadX, y: 60)
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let rel = min(max(val.location.x / width, 0), 1)
                            let t = Double(rel) * dur
                            currentTime = t
                            onSeek(t)
                        }
                )
            }
            .frame(height: 120)
        }
        .padding(14)
        .liquidGlassSurface(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }

    private func timeRuler(width: CGFloat, duration: TimeInterval) -> some View {
        let ticks = 7
        return HStack {
            ForEach(0..<ticks, id: \.self) { i in
                let t = duration * Double(i) / Double(max(ticks - 1, 1))
                Text(formatMMSS(t))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                if i < ticks - 1 {
                    Spacer()
                }
            }
        }
        .frame(width: width)
    }

    private func formatMMSS(_ t: TimeInterval) -> String {
        let s = max(0, Int(round(t)))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
