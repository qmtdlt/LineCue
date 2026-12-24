import SwiftUI

struct PlaybackControls: View {
    @Environment(Playback.self) private var player
    let chapter: Chapter
    @Binding var following: Bool
    private let speeds: [Float] = [0.8, 1, 1.25, 1.5, 2]

    var body: some View {
        VStack(spacing: 10) {
            ProgressTrack(chapter: chapter, following: $following)
            HStack(spacing: 0) {
                speed
                Spacer()
                skip(-15, symbol: "gobackward.15", label: "后退 15 秒")
                Spacer()
                Button { player.toggle() } label: {
                    ZStack {
                        Circle().fill(.white).shadow(color: .black.opacity(0.32), radius: 14, y: 8)
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 27, weight: .bold))
                            .foregroundStyle(.black)
                            .offset(x: player.isPlaying ? 0 : 2)
                        if player.isLoading {
                            Circle().trim(from: 0.05, to: 0.8)
                                .stroke(.gray, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .padding(4)
                        }
                    }
                    .frame(width: 66, height: 66)
                }
                .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                .accessibilityValue(player.isLoading ? "载入中" : "")
                Spacer()
                skip(30, symbol: "goforward.30", label: "前进 30 秒")
                Spacer()
                sleep
            }
        }
    }

    private func skip(_ seconds: Double, symbol: String, label: String) -> some View {
        Button {
            player.skip(seconds)
            following = true
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 31, weight: .medium))
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .disabled(player.isLoading)
    }

    private var speed: some View {
        Menu {
            Picker("播放倍速", selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
                ForEach(speeds, id: \.self) { speed in
                    Text("\(String(speed))×").tag(speed)
                }
            }
        } label: {
            Text("\(String(player.speed))×")
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .frame(width: 48, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("播放倍速")
        .accessibilityValue("\(String(player.speed)) 倍")
    }

    private var sleep: some View {
        Menu {
            Button("15 分钟") { player.setSleep(minutes: 15) }
            Button("30 分钟") { player.setSleep(minutes: 30) }
            Button("本章结束") { player.setSleep(minutes: 0) }
            Button("关闭定时") { player.setSleep(minutes: nil) }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "moon").font(.system(size: 21, weight: .medium))
                if let label = player.sleepLabel { Text(label).font(.caption2.bold()) }
            }
            .foregroundStyle(player.sleepLabel == nil ? Color.white : Color.yellow)
            .frame(width: 48, height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("睡眠定时")
        .accessibilityValue(player.sleepLabel ?? "关闭")
    }
}

private struct ProgressTrack: View {
    @Environment(Playback.self) private var player
    let chapter: Chapter
    @Binding var following: Bool
    @GestureState private var scrubbing: Double?

    var body: some View {
        let seconds = scrubbing ?? min(max(0, player.position), chapter.durationSec)
        let fraction = seconds / chapter.durationSec
        VStack(spacing: 0) {
            GeometryReader { size in
                let width = max(1, size.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22)).frame(height: 5)
                    Capsule().fill(.white).frame(width: fraction * width, height: 5)
                    ForEach(chapter.subsections) { section in
                        if section.startSec > 0 {
                            Capsule().fill(.white.opacity(0.75)).frame(width: 2, height: 8)
                                .offset(x: width * section.startSec / chapter.durationSec - 1)
                        }
                    }
                    Circle().fill(.white).frame(width: 14, height: 14)
                        .scaleEffect(scrubbing == nil ? 1 : 1.35)
                        .offset(x: fraction * width - 7)
                }
                .frame(width: width, height: size.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($scrubbing) { value, position, _ in
                        position = min(1, max(0, value.location.x / width)) * chapter.durationSec
                    }
                    .onEnded { value in
                        seek(min(1, max(0, value.location.x / width)) * chapter.durationSec)
                    }
                )
            }
            .frame(height: 30)
            HStack {
                Text(seconds.playerTime)
                Spacer()
                Text("−\((chapter.durationSec - seconds).playerTime)")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.68))
        }
        .disabled(player.isLoading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("本章进度")
        .accessibilityValue("\(seconds.playerTime)，共 \(chapter.durationSec.playerTime)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(min(seconds + 15, chapter.durationSec))
            case .decrement: seek(max(0, seconds - 15))
            @unknown default: break
            }
        }
    }

    private func seek(_ seconds: Double) {
        player.seek(to: seconds)
        following = true
    }
}
