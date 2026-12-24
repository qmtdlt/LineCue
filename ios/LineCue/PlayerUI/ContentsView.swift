import SwiftUI

struct ContentsView: View {
    @Environment(Playback.self) private var player
    @Environment(\.dismiss) private var dismiss
    let book: Book
    let selection: (Chapter, Double) -> Void

    var body: some View {
        let progress = player.progress(for: book)
        let current = progress.chapter.section(at: progress.seconds)
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("《\(book.title)》目录").font(.headline).lineLimit(2)
                    Text("\(book.chapters.count) 章 · 点按章节或小节开始收听")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.bold()).frame(width: 30, height: 30)
                        .background(.white.opacity(0.14), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("关闭目录")
            }
            .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 12)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(book.chapters) { chapter in
                            chapterGroup(chapter, active: progress.chapter.id == chapter.id, currentSection: current)
                                .id(chapter.id)
                        }
                    }
                    .padding(16)
                }
                .onAppear { reader.scrollTo(progress.chapter.id, anchor: .top) }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .presentationDetents([.fraction(0.78), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(red: 0.094, green: 0.094, blue: 0.114))
    }

    private func chapterGroup(_ chapter: Chapter, active: Bool, currentSection: Subsection?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        return VStack(spacing: 0) {
            Button { jump(chapter, to: 0) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chapter.title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                        Text(chapter.durationSec.playerTime)
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if active {
                        Text("当前").font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(.white.opacity(0.14), in: Capsule())
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            if !chapter.subsections.isEmpty { Divider() }
            ForEach(chapter.subsections) { section in
                let selected = active && section.id == currentSection?.id
                Button { jump(chapter, to: section.startSec) } label: {
                    HStack(spacing: 8) {
                        if selected { Image(systemName: "play.fill").font(.caption2) }
                        Text(section.title).multilineTextAlignment(.leading)
                        Spacer()
                        Text(section.startSec.playerTime)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(selected ? Color.yellow : .white.opacity(0.6))
                    }
                    .font(.footnote.weight(selected ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(selected ? 1 : 0.76))
                    .padding(.leading, 26).padding(.trailing, 14).padding(.vertical, 6)
                    .frame(minHeight: 44)
                    .background(.white.opacity(selected ? 0.09 : 0))
                    .contentShape(Rectangle())
                }
            }
        }
        .background(.white.opacity(active ? 0.09 : 0.05))
        .clipShape(shape)
        .overlay(shape.stroke(.white.opacity(active ? 0.24 : 0.06), lineWidth: 1))
    }

    private func jump(_ chapter: Chapter, to time: Double) {
        selection(chapter, time)
        dismiss()
    }
}

extension Chapter {
    func section(at time: Double) -> Subsection? {
        subsections.last { $0.startSec <= time }
    }
}

extension Double {
    var playerTime: String {
        let seconds = Int(max(0, self))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
