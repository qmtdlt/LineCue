import SwiftUI
import UIKit

struct TranscriptStage: View {
    @Environment(Playback.self) private var player
    let book: Book
    let chapter: Chapter
    let horizontalPadding: CGFloat
    @Binding var following: Bool
    let clipRecorder: ClipRecorder
    let onShareClip: (ClipArtifact) -> Void
    let onPreviewClip: (ClipArtifact) -> Void

    @State private var edgeHintTrigger = 0

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                BookCover(book: book)
                    .frame(width: 38, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(chapter.title).font(.subheadline.weight(.semibold))
                    Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, horizontalPadding)
            Divider()
                .padding(.horizontal, horizontalPadding)
            if player.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !player.cues.isEmpty {
                FollowAlong(cues: player.cues, chapter: chapter, active: player.currentCue,
                            focus: player.readingPosition, following: $following,
                            onUserScroll: { edgeHintTrigger += 1 })
                    .padding(.horizontal, horizontalPadding)
                    .overlay {
                        ClipRecordingOverlay(
                            book: book,
                            horizontalPadding: horizontalPadding,
                            edgeHintTrigger: edgeHintTrigger,
                            recorder: clipRecorder,
                            onOpenShare: onShareClip,
                            onOpenPreview: onPreviewClip
                        )
                    }
            } else if !player.paragraphs.isEmpty {
                let paragraphs = player.paragraphs
                Label("本章暂无逐句时间轴，可手动滚动阅读", systemImage: "info.circle")
                    .font(.caption)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, horizontalPadding)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(paragraphs.indices, id: \.self) { index in
                            Text(paragraphs[index]).font(.body).lineSpacing(7)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                }
            } else {
                Text("本章暂无原文").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var subtitle: String {
        let hint = player.cues.isEmpty ? nil : "点任意一句跳播"
        return [chapter.section(at: player.position)?.title ?? book.title, hint]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

private struct FollowAlong: View {
    @Environment(Playback.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .title) private var typeSize: CGFloat = 27
    let cues: [Cue]
    let chapter: Chapter
    let active: Cue?
    let focus: Cue?
    @Binding var following: Bool
    let onUserScroll: () -> Void

    @State private var turn: SentenceTurn?
    @State private var rowHeight: CGFloat = 0

    var body: some View {
        GeometryReader { viewport in
            let inset = min(viewport.size.height * 0.10, 54)
            let sideInset = textInset(for: viewport.size.width)
            ScrollViewReader { reader in
                ScrollView {
                    // Cues are immutable for the lifetime of a chapter.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(cues.indices, id: \.self) { index in
                            sentence(at: index, sideInset: sideInset)
                                .id(index)
                        }
                    }
                    .padding(.bottom, max(0, viewport.size.height - inset - typeSize * 2))
                    .modifier(TurnProgress(target: turn?.index ?? 0))
                }
                .contentMargins(.top, inset, for: .scrollContent)
                .scrollIndicators(.hidden)
                .mask(LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.10),
                    .init(color: .black, location: 0.78), .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom))
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting {
                        following = false
                        onUserScroll()
                    }
                }
                .onChange(of: following ? focus?.id : nil, initial: true) { previous, current in
                    if let current { follow(current, continuing: previous != nil, in: reader) }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if !following {
                Button { following = true } label: {
                    Label("回到当前句", systemImage: "scope")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 15).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.2)))
                }
                .padding(.bottom, 8)
            }
        }
    }

    private func follow(_ id: String, continuing: Bool, in reader: ScrollViewProxy) {
        let next = (turn?.index ?? -1) + 1
        let adjacent = continuing && cues.indices.contains(next) && cues[next].id == id
        guard let index = adjacent ? next : cues.firstIndex(where: { $0.id == id }) else { return }

        // Position the scroll view once. Rows then move from their previous
        // positions without competing with a second, native scroll animation.
        reader.scrollTo(index, anchor: .top)
        if adjacent && !reduceMotion && rowHeight > 0 {
            let seconds = (cues[index].endSec - cues[index].startSec) / Double(player.speed)
            let duration = min(0.50, seconds * 0.70)
            withAnimation(.timingCurve(0.26, 0.5, 0.24, 1, duration: duration)) {
                turn = SentenceTurn(index: index, travel: rowHeight, duration: duration)
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                turn = SentenceTurn(index: index, travel: 0, duration: 0)
            }
        }
    }

    // Share the space left after fitting whole Chinese characters across both
    // margins. Round down so pixel rounding won't push a character to the next line.
    private func textInset(for width: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: typeSize, weight: .bold)
        let advance = ("汉" as NSString).size(withAttributes: [.font: font]).width
        guard advance > 0, width >= advance else { return 0 }
        let columns = floor(width / advance)
        return floor((width - columns * advance) / 2)
    }

    private func sentence(at index: Int, sideInset: CGFloat) -> some View {
        let cue = cues[index]
        let selected = cue.id == active?.id
        let distance = turn.map { index - $0.index } ?? (cue.id == focus?.id ? 0 : 1)
        let appearance = SentenceAppearance(distance: distance, following: following,
                                            selected: selected, highContrast: contrast == .increased)
        let duration = following && selected && distance == 0 ? turn?.duration ?? 0 : 0
        let brightening = duration > 0
            ? Animation.easeInOut(duration: duration * 0.55).delay(duration * 0.40)
            : .easeOut(duration: 0.18)
        return Button {
            player.seek(to: cue.startSec, autoplay: true)
            following = true
        } label: {
            Text(cue.displayText)
                .font(.system(size: typeSize, weight: .bold))
                .lineSpacing(typeSize * 0.20)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .blur(radius: appearance.blur)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: appearance.blur)
                .opacity(appearance.opacity)
                .animation(reduceMotion ? nil : brightening, value: appearance.opacity)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, sideInset)
                .padding(.vertical, typeSize * 0.52)
                .contentShape(Rectangle())
        }
        .overlay(alignment: .topLeading) {
            if !following, let section = chapter.subsections.first(where: { $0.startSec == cue.startSec }) {
                Text(section.title).font(.caption.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.leading, sideInset)
                    .offset(y: -typeSize * 0.25)
                    .allowsHitTesting(false)
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            index == turn?.index ? proxy.size.height : 0
        } action: { height in
            if height > 0 { rowHeight = height }
        }
        .modifier(SentenceTrail(distance: distance, travel: reduceMotion ? 0 : turn?.travel ?? 0))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("从这句开始播放")
    }
}

private struct SentenceAppearance {
    let blur: CGFloat
    let opacity: Double

    init(distance: Int, following: Bool, selected: Bool, highContrast: Bool) {
        if !following || highContrast {
            blur = 0
            opacity = selected ? 1 : 0.72
        } else if distance == 0 {
            // Keep the last sentence in focus through pauses in narration.
            blur = 0
            opacity = selected ? 1 : 0.80
        } else {
            let depth = min(abs(distance), 4)
            blur = CGFloat(depth) * 0.95 + (distance < 0 ? 0.7 : 0)
            opacity = 0.62 - 0.09 * Double(depth) - (distance < 0 ? 0.10 : 0)
        }
    }
}

private struct SentenceTurn {
    let index: Int
    let travel: CGFloat
    let duration: TimeInterval
}

private extension EnvironmentValues {
    @Entry var turnProgress: CGFloat = 1
}

/// Animate once above the lazy stack so even rows loaded mid-turn join in sync.
private struct TurnProgress: ViewModifier, Animatable {
    let target: Int
    var animatableData: CGFloat

    init(target: Int) {
        self.target = target
        animatableData = CGFloat(target)
    }

    func body(content: Content) -> some View {
        let progress = min(1, max(0, 1 + animatableData - CGFloat(target)))
        content.environment(\.turnProgress, progress)
    }
}

private struct SentenceTrail: ViewModifier {
    @Environment(\.turnProgress) private var progress
    let distance: Int
    let travel: CGFloat

    func body(content: Content) -> some View {
        let order = min(4, max(0, distance + 1))
        let remaining = 1 - pow(progress, 1 + 0.72 * CGFloat(order))
        content.modifier(SentenceTranslation(y: travel * remaining))
    }
}

// Progress is already interpolated. Animating the offset again would make the
// first frame jump to the destination before moving back to the starting point.
private struct SentenceTranslation: GeometryEffect {
    let y: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 0, y: y))
    }
}
