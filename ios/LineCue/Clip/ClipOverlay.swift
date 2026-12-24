import SwiftUI
import UIKit

/// Overlays the scrolling transcript stage with:
/// 1. Right-edge swipe-left gesture ("一滑即录") to start recording the transcript region.
/// 2. Red framing border + docked recording pill ("右滑结束") while recording.
/// 3. Bottom-left iOS screenshot-style floating video preview box with one-tap Share & Save.
struct ClipRecordingOverlay: View {
    @Environment(Playback.self) private var player
    @Environment(Library.self) private var library
    let book: Book
    let recorder: ClipRecorder
    let onOpenShare: (ClipArtifact) -> Void
    let onOpenPreview: (ClipArtifact) -> Void

    @State private var armPull: CGFloat = 0
    @State private var armThresholdCrossed = false
    @State private var stopPush: CGFloat = 0
    @State private var stopThresholdCrossed = false
    @State private var flashOpacity: Double = 0
    @State private var pulse = false

    private let armThreshold: CGFloat = 56
    private let stopThreshold: CGFloat = 44

    private var themeUIColor: UIColor { UIColor(library.theme(for: book)) }
    private var bookCoverImage: UIImage? { library.artwork[book.id] }

    var body: some View {
        ZStack {
            // 1. Frame outline around the scrolling transcript stage
            if recorder.isRecording {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.red.opacity(0.9), lineWidth: 2)
                    .shadow(color: .red.opacity(0.28), radius: 10)
                    .allowsHitTesting(false)
            } else if armPull > 6 {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        armThresholdCrossed ? Color.red.opacity(0.85) : Color.white.opacity(0.35),
                        lineWidth: 1.5
                    )
                    .allowsHitTesting(false)
            }

            // 2. Capture shutter flash on stop
            if flashOpacity > 0 {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.white.opacity(flashOpacity))
                    .allowsHitTesting(false)
            }

            // 3. Top-left recording status pill
            if recorder.isRecording {
                VStack {
                    HStack {
                        recordingHeaderBadge
                        Spacer()
                    }
                    .padding(.top, 8)
                    .padding(.leading, 8)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .topLeading)))
            }

            // 4. Right-edge swipe-left trigger zone (when not currently recording)
            if !recorder.isRecording && recorder.canRecord(player: player) {
                HStack {
                    Spacer()
                    rightEdgeTrigger
                }
            }

            // 5. Pull-out arming capsule while dragging left from right edge
            if armPull > 4 && !recorder.isRecording {
                HStack {
                    Spacer()
                    armingCapsule
                        .padding(.trailing, 8)
                        .offset(x: max(0, 44 - armPull * 0.72))
                }
                .allowsHitTesting(false)
            }

            // 6. Docked right-edge recording widget (swipe right to finish)
            if recorder.isRecording {
                HStack {
                    Spacer()
                    recordingDockedWidget
                        .padding(.trailing, 6)
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            // 7. Bottom-left floating video preview box (cleanly inside transcript stage, above controls)
            if recorder.isExporting || recorder.activeArtifact != nil {
                VStack {
                    Spacer()
                    HStack {
                        floatingPreviewCard
                            .padding(.leading, 6)
                            .padding(.bottom, 8)
                        Spacer()
                    }
                }
                .transition(.asymmetric(
                    insertion: .scale(scale: 1.35, anchor: .center).combined(with: .opacity),
                    removal: .scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity)
                ))
            }

            // 8. Transient status toast at top
            if let message = recorder.toastMessage {
                VStack {
                    Text(message)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(white: 0.12).opacity(0.95), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
                        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
                        .padding(.top, 10)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: recorder.phase)
        .animation(.easeOut(duration: 0.22), value: recorder.toastMessage)
        .onChange(of: recorder.isRecording) { _, isRec in
            if isRec {
                pulse = false
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            } else {
                pulse = false
            }
        }
    }

    // MARK: - Subviews

    private var rightEdgeTrigger: some View {
        ZStack(alignment: .trailing) {
            Color.clear
                .frame(width: 34)
                .contentShape(Rectangle())
            HStack(spacing: 2) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(armPull > 4 ? 0.1 : 0.42))
                Capsule()
                    .fill(.white.opacity(armPull > 4 ? 0.65 : 0.35))
                    .frame(width: 4, height: 46)
            }
            .padding(.trailing, 2)
            .allowsHitTesting(false)
        }
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    let dx = -value.translation.width
                    guard dx > 0, dx > abs(value.translation.height) * 0.8 || armPull > 8 else { return }
                    armPull = min(110, dx)
                    let crossed = armPull >= armThreshold
                    if crossed != armThresholdCrossed {
                        armThresholdCrossed = crossed
                        if crossed {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        }
                    }
                }
                .onEnded { _ in
                    let shouldStart = armPull >= armThreshold
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        armPull = 0
                        armThresholdCrossed = false
                    }
                    if shouldStart {
                        recorder.startRecording(player: player, themeColor: themeUIColor, coverImage: bookCoverImage)
                    }
                }
        )
        .accessibilityLabel("左滑开始录制原文视频")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            recorder.startRecording(player: player, themeColor: themeUIColor, coverImage: bookCoverImage)
        }
    }

    private var armingCapsule: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.red.opacity(armThresholdCrossed ? 0.3 : 0.18))
                    .frame(width: 30, height: 30)
                Circle()
                    .fill(Color.red)
                    .frame(width: armThresholdCrossed ? 14 : 11, height: armThresholdCrossed ? 14 : 11)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(armThresholdCrossed ? "松手开始录制" : "继续左滑开始录制")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Text("将截取当前滚动原文")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(white: 0.1).opacity(0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(armThresholdCrossed ? Color.red.opacity(0.85) : Color.white.opacity(0.2), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
    }

    private var recordingHeaderBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color.red)
                .frame(width: 7, height: 7)
                .opacity(pulse ? 0.35 : 1)
            Text("录制原文")
                .font(.caption2.weight(.semibold))
            Text(formattedDuration(recorder.elapsedSec))
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(Color.red.opacity(0.95))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.72), in: Capsule())
        .overlay(Capsule().stroke(Color.red.opacity(0.55), lineWidth: 1))
    }

    private var recordingDockedWidget: some View {
        HStack(spacing: 8) {
            VStack(spacing: 4) {
                Button {
                    finishRecordingWithFlash()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 28, height: 28)
                            .shadow(color: .red.opacity(0.45), radius: 6)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(.white)
                            .frame(width: 10, height: 10)
                    }
                }
                .accessibilityLabel("结束录制")
                Text(formattedDuration(recorder.elapsedSec))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
            }
            Rectangle()
                .fill(.white.opacity(0.16))
                .frame(width: 1, height: 34)
            HStack(spacing: 2) {
                Text(stopThresholdCrossed ? "松手完成" : "右滑结束")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(stopThresholdCrossed ? Color.green : Color.white.opacity(0.92))
                Image(systemName: stopThresholdCrossed ? "checkmark" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(stopThresholdCrossed ? Color.green : Color.red.opacity(0.9))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(Color(white: 0.08).opacity(0.94), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(stopThresholdCrossed ? Color.green.opacity(0.75) : Color.red.opacity(0.65), lineWidth: 1.2)
        )
        .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
        .offset(x: stopPush)
        .opacity(max(0.45, 1.0 - Double(stopPush / 120)))
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    let dx = max(0, value.translation.width)
                    stopPush = min(84, dx)
                    let crossed = stopPush >= stopThreshold
                    if crossed != stopThresholdCrossed {
                        stopThresholdCrossed = crossed
                        if crossed {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        }
                    }
                }
                .onEnded { _ in
                    let shouldStop = stopPush >= stopThreshold
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        stopPush = 0
                        stopThresholdCrossed = false
                    }
                    if shouldStop {
                        finishRecordingWithFlash()
                    }
                }
        )
    }

    private var floatingPreviewCard: some View {
        VStack(spacing: 6) {
            if let artifact = recorder.activeArtifact {
                ZStack {
                    ClipLoopPlayerView(url: artifact.videoURL, muted: true)
                        .frame(width: 112, height: 142)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture { onOpenPreview(artifact) }

                    VStack {
                        HStack {
                            HStack(spacing: 3) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 8))
                                    .foregroundStyle(Color.red)
                                Text(shortDuration(artifact.durationSec))
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                            Spacer()

                            Button {
                                recorder.dismissPreview()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .frame(width: 22, height: 22)
                                    .background(Color.black.opacity(0.68), in: Circle())
                            }
                            .accessibilityLabel("关闭视频小窗")
                        }
                        .padding(6)
                        Spacer()
                    }
                }
                .frame(width: 112, height: 142)

                HStack(spacing: 5) {
                    Button {
                        onOpenShare(artifact)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 11, weight: .bold))
                            Text("分享")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(.white, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .accessibilityLabel("分享视频")

                    Button {
                        recorder.saveToPhotos(artifact)
                    } label: {
                        Group {
                            if recorder.isSavingToPhotos {
                                ProgressView()
                                    .scaleEffect(0.65)
                                    .tint(.white)
                            } else {
                                Image(systemName: "arrow.down.to.line")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .disabled(recorder.isSavingToPhotos)
                    .accessibilityLabel("保存到相册")
                }
                .frame(width: 112)
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                    Text("生成视频中…")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .frame(width: 112, height: 142)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(6)
        .background(Color(red: 0.085, green: 0.085, blue: 0.11), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.white.opacity(0.24), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.75), radius: 18, y: 10)
    }

    private func finishRecordingWithFlash() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        flashOpacity = 0.65
        withAnimation(.easeOut(duration: 0.34)) {
            flashOpacity = 0
        }
        recorder.stopRecording(player: player, themeColor: themeUIColor, coverImage: bookCoverImage)
    }

    private func formattedDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func shortDuration(_ seconds: Double) -> String {
        let total = max(1, Int(round(seconds)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Full-screen preview sheet when tapping the floating video thumbnail.
struct ClipPreviewSheet: View {
    let artifact: ClipArtifact
    let recorder: ClipRecorder
    @Environment(\.dismiss) private var dismiss
    @State private var showShareSheet = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                ClipLoopPlayerView(url: artifact.videoURL, muted: false, videoGravity: .resizeAspect)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(.white.opacity(0.16), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
                    .padding(.horizontal, 20)

                HStack(spacing: 12) {
                    Button {
                        recorder.saveToPhotos(artifact)
                    } label: {
                        Label(recorder.isSavingToPhotos ? "正在保存…" : "存到相册", systemImage: "arrow.down.to.line")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(recorder.isSavingToPhotos)

                    Button {
                        showShareSheet = true
                    } label: {
                        Label("分享视频", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, 20)

                if let toast = recorder.toastMessage {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.green)
                }

                Spacer(minLength: 8)
            }
            .padding(.top, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.06, green: 0.06, blue: 0.08).ignoresSafeArea())
            .navigationTitle("视频预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
            .sheet(isPresented: $showShareSheet) {
                ActivityShareSheet(items: [artifact.videoURL]) { completed in
                    if completed {
                        recorder.showToast("分享完成")
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .preferredColorScheme(.dark)
    }
}
