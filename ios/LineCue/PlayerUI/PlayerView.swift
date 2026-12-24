import SwiftUI

struct PlayerView: View {
    @Environment(Library.self) private var library
    @Environment(Playback.self) private var player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("showTranscript") private var showTranscript = false
    @State private var contents: Book?
    @State private var following = true
    @State private var clipRecorder = ClipRecorder()
    @State private var sharingClip: ClipArtifact?
    @State private var previewingClip: ClipArtifact?
    @State private var resumeAfterPreview = false

    var body: some View {
        Group {
            if let book = player.book, let chapter = player.chapter {
                GeometryReader { size in
                    let sidePadding: CGFloat = size.size.width < 375 ? 16 : 22
                    VStack(spacing: 8) {
                        header(book, chapter)
                            .padding(.horizontal, sidePadding)
                        if showTranscript {
                            TranscriptStage(
                                book: book,
                                chapter: chapter,
                                horizontalPadding: sidePadding,
                                following: $following,
                                clipRecorder: clipRecorder,
                                onShareClip: { artifact in sharingClip = artifact },
                                onPreviewClip: { artifact in
                                    resumeAfterPreview = player.isPlaying
                                    if player.isPlaying { player.pause() }
                                    previewingClip = artifact
                                }
                            )
                            .id(chapter.id)
                        } else {
                            CoverStage(book: book, chapter: chapter, openContents: { contents = book }) {
                                switchMode()
                            }
                            .padding(.horizontal, sidePadding)
                        }
                        VStack(spacing: size.size.height < 650 ? 8 : 14) {
                            PlaybackControls(chapter: chapter, following: $following)
                                .id(chapter.id)
                            utilityBar(book)
                        }
                        .padding(.horizontal, sidePadding)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 4)
                    .padding(.bottom, size.safeAreaInsets.bottom == 0 ? 12 : 2)
                }
                .background { playerBackground(library.theme(for: book)) }
                .onChange(of: chapter.id) {
                    following = true
                    if clipRecorder.isRecording { clipRecorder.cancel() }
                }
                .onChange(of: showTranscript) { _, visible in
                    if !visible && clipRecorder.isRecording { clipRecorder.cancel() }
                }
                .onDisappear {
                    clipRecorder.cancel()
                }
            } else {
                VStack(spacing: 24) {
                    if player.isLoading {
                        ProgressView("正在载入…")
                    } else {
                        Text("当前没有播放中的书籍")
                    }
                    Button("返回书架") { dismiss() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .preferredColorScheme(.dark)
        .onChange(of: player.book?.id) {
            if player.book == nil { dismiss() }
        }
        .sheet(item: $contents) { book in
            ContentsView(book: book) { chapter, time in
                following = true
                player.play(book, chapter: chapter, at: time)
            }
        }
        .sheet(item: $previewingClip, onDismiss: {
            if resumeAfterPreview {
                resumeAfterPreview = false
                player.resume()
            }
        }) { artifact in
            ClipPreviewSheet(artifact: artifact, recorder: clipRecorder)
        }
        .sheet(item: $sharingClip) { artifact in
            ActivityShareSheet(items: [artifact.videoURL]) { completed in
                if completed {
                    clipRecorder.showToast("分享完成")
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func header(_ book: Book, _ chapter: Chapter) -> some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: { roundIcon("chevron.down") }
                .accessibilityLabel("返回书架")
            Button { contents = book } label: {
                HeaderTitle(book: book, chapter: chapter)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("打开目录")
            Menu {
                Button("查看章节与小节目录", systemImage: "list.bullet") { contents = book }
                if library.downloads[book.id] != nil {
                    Button("取消缓存", systemImage: "xmark.circle") { library.toggleCache(book) }
                } else if library.isCached(book) {
                    Button("清理本书本地缓存", systemImage: "trash") { library.toggleCache(book) }
                } else {
                    Button("离线缓存整本书", systemImage: "arrow.down.circle") { library.toggleCache(book) }
                }
                Button("从书架移除（仅本机隐藏）", systemImage: "eye.slash", role: .destructive) {
                    library.hide(book)
                    dismiss()
                }
            } label: { roundIcon("ellipsis") }
            .accessibilityLabel("更多操作")
        }
    }

    private func roundIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 36, height: 36)
            .background(.white.opacity(0.12), in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private func utilityBar(_ book: Book) -> some View {
        let cached = library.isCached(book)
        return HStack(spacing: 6) {
            Button(action: switchMode) {
                utilityLabel(showTranscript ? "封面" : "原文", showTranscript ? "book.closed" : "text.bubble",
                             selected: showTranscript)
            }
            Spacer(minLength: 0)
            Button { if !cached { library.toggleCache(book) } } label: {
                utilityLabel(library.cacheLabel(for: book), cached ? "checkmark" : "arrow.down.circle")
            }
            .disabled(cached || library.downloads[book.id] != nil)
            Spacer(minLength: 0)
            Button { contents = book } label: { utilityLabel("目录", "list.bullet") }
        }
    }

    private func utilityLabel(_ title: String, _ symbol: String, selected: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(title)
        }
        .font(.system(size: 13, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .foregroundStyle(selected ? Color.black : .white)
        .padding(.horizontal, 13)
        .frame(height: 38)
        .background(selected ? .white : Color.white.opacity(0.09), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func switchMode() {
        following = true
        showTranscript.toggle()
    }

    private func playerBackground(_ tint: Color) -> some View {
        GeometryReader { size in
            ZStack {
                Color(red: 0.045, green: 0.045, blue: 0.06)
                RadialGradient(colors: [tint, tint.opacity(0.42), .clear],
                               center: UnitPoint(x: 0.22, y: 0.16), startRadius: 0,
                               endRadius: max(size.size.height, size.size.width))
                LinearGradient(colors: [.black.opacity(0.18), .black.opacity(0.32), .black.opacity(0.72)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
    }
}

private struct HeaderTitle: View {
    @Environment(Playback.self) private var player
    let book: Book
    let chapter: Chapter

    var body: some View {
        let section = chapter.section(at: player.position)
        VStack(spacing: 3) {
            Text(book.title).font(.subheadline.weight(.semibold))
            Text([chapter.title, section?.title].compactMap { $0 }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
        }
        .lineLimit(1)
    }
}

private struct CoverStage: View {
    @Environment(Playback.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let book: Book
    let chapter: Chapter
    let openContents: () -> Void
    let openTranscript: () -> Void

    var body: some View {
        GeometryReader { size in
            let compact = size.size.height < 345
            let width = max(0, min(252, size.size.width * 0.76, (size.size.height - (compact ? 82 : 132)) / 1.35))
            VStack(spacing: compact ? 8 : 22) {
                BookCover(book: book)
                    .frame(width: width, height: width * 1.35)
                    .clipShape(RoundedRectangle(cornerRadius: width * 0.065))
                    .shadow(color: .black.opacity(0.45), radius: 23, y: 18)
                    .scaleEffect(player.isPlaying || reduceMotion ? 1 : 0.91)
                    .animation(.easeInOut(duration: 0.4), value: player.isPlaying)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    if !compact, let section = chapter.section(at: player.position) {
                        Button(action: openContents) {
                            Label(section.title, systemImage: "list.bullet")
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(.white.opacity(0.14), in: Capsule())
                        }
                    }
                    Text(chapter.title).font(.title3.bold()).lineLimit(1)
                    Button(action: openTranscript) {
                        Text(preview)
                            .font(.footnote).lineSpacing(3)
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityHint("查看原文")
                }
            }
            .frame(width: size.size.width, height: size.size.height)
        }
    }

    private var preview: String {
        if player.isLoading { return "正在载入…" }
        if let cue = player.readingPosition { return "“\(cue.displayText)”" }
        if player.cues.isEmpty {
            return player.paragraphs.isEmpty ? "本章暂无原文" : "本章暂无逐句时间轴，点此阅读原文"
        }
        return "点此查看原文"
    }
}
