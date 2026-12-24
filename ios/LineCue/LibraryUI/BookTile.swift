import SwiftUI

struct BookTile: View {
    @Environment(Library.self) private var library
    @Environment(Playback.self) private var player
    let book: Book
    let open: () -> Void
    let browse: () -> Void

    var body: some View {
        let progress = player.progress(for: book)
        let percent = progress.fraction < 0.01 ? "<1%" : "\(Int(progress.fraction * 100))%"
        let cached = library.isCached(book)
        let downloading = library.downloads[book.id] != nil
        VStack(spacing: 8) {
            Button(action: open) {
                BookCover(book: book)
                    .aspectRatio(3 / 4.15, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.14), radius: 6, y: 5)
                    .overlay(alignment: .bottom) {
                        HStack(spacing: 3) {
                            if player.book?.id == book.id && player.isPlaying {
                                badge("播放中", icon: "waveform")
                            }
                            Spacer(minLength: 0)
                            if downloading {
                                badge(library.cacheLabel(for: book), icon: "arrow.down")
                            } else if cached {
                                badge("离线", icon: "checkmark")
                            } else if library.shelf.source.isDrive {
                                badge("云端", icon: "cloud")
                            }
                        }.padding(7)
                    }
            }
            .accessibilityLabel(book.title)
            .accessibilityHint("打开并继续播放")
            ProgressView(value: progress.fraction).tint(library.theme(for: book))
                .accessibilityLabel("全书进度")
            HStack(spacing: 0) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title).font(.subheadline.weight(.semibold))
                        Text(progress.fraction > 0 ? "\(progress.chapter.title) · \(percent)" : "未开始 · \(book.chapters.count) 章")
                            .font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                Menu {
                    Button("查看章节与小节目录", systemImage: "list.bullet", action: browse)
                    Button(downloading ? "取消缓存" : cached ? "清理本书本地缓存" : "离线缓存整本书",
                           systemImage: downloading ? "xmark" : cached ? "trash" : "arrow.down.circle") {
                        library.toggleCache(book)
                    }
                    Button("从书架移除（仅本机隐藏）", systemImage: "eye.slash", role: .destructive) {
                        library.hide(book)
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 36, height: 42).contentShape(Rectangle())
                }
                .accessibilityLabel("\(book.title)更多操作")
            }
        }
        .buttonStyle(.plain)
    }

    private func badge(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 10, weight: .semibold))
            .labelStyle(.titleAndIcon).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(.black.opacity(0.53), in: Capsule())
    }
}

struct MiniPlayer: View {
    @Environment(Playback.self) private var player
    let book: Book
    let chapter: Chapter
    let expand: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: expand) {
                HStack(spacing: 12) {
                    BookCover(book: book).frame(width: 35, height: 46)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(book.title).font(.subheadline.weight(.semibold))
                        Text(chapter.title).font(.caption).foregroundStyle(.white.opacity(0.7))
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .padding(.horizontal, 12).frame(height: 66)
        .background(Color(white: 0.105))
        .overlay(alignment: .bottom) {
            ProgressView(value: player.position, total: chapter.durationSec).tint(.white)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
    }
}
