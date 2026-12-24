import SwiftUI

struct ShelfView: View {
    @Environment(Library.self) private var library
    @Environment(Playback.self) private var player
    @State private var panel: Panel?
    @State private var showingPlayer = false
    @State private var playOnDismiss = false
    @State private var sourcePicker: SourcePicker?
    @ScaledMetric(relativeTo: .body) private var minCover: CGFloat = 142

    private enum Panel: Identifiable {
        case settings, contents(Book)
        var id: String {
            switch self {
            case .settings: "settings"
            case .contents(let book): book.id
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            if library.offline {
                HStack {
                    Label("当前离线，可收听已下载的章节", systemImage: "wifi.slash")
                        .font(.footnote)
                    Spacer()
                    Button("管理") { panel = .settings }.font(.footnote.bold())
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(.orange.opacity(0.08))
            }
            if let message = library.message {
                HStack(alignment: .top) {
                    Text(message).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                    Button("关闭", systemImage: "xmark.circle.fill") { library.dismissMessage() }
                        .labelStyle(.iconOnly)
                }
                .foregroundStyle(.secondary)
                .padding().background(.orange.opacity(0.08))
            }
            if !library.ready || (library.syncing && library.books.isEmpty) {
                ProgressView("正在读取书架…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if library.books.isEmpty {
                EmptyShelf(picker: $sourcePicker) { panel = .settings }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: minCover), spacing: 18)], spacing: 24) {
                        ForEach(library.books) { book in
                            BookTile(book: book, open: {
                                showingPlayer = player.play(book)
                            }, browse: { panel = .contents(book) })
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 22)
                }
                .refreshable { await library.refresh() }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let book = player.book, let chapter = player.chapter {
                MiniPlayer(book: book, chapter: chapter) { showingPlayer = true }
                    .padding(.horizontal, 14).padding(.bottom, 6)
            }
        }
        .background(Color(white: 0.98))
        .preferredColorScheme(.light)
        .sheet(item: $panel, onDismiss: {
            if playOnDismiss {
                playOnDismiss = false
                showingPlayer = true
            }
        }) { panel in
            switch panel {
            case .settings: SettingsView().libraryAlerts(library)
            case .contents(let book):
                ContentsView(book: book) { chapter, time in
                    playOnDismiss = player.play(book, chapter: chapter, at: time)
                }
            }
        }
        .fullScreenCover(isPresented: $showingPlayer) { PlayerView().libraryAlerts(library) }
        .sourcePicker($sourcePicker)
        .libraryAlerts(library)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("书架").font(.system(size: 31, weight: .bold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 5) {
                    Circle().fill(library.syncing || library.offline || library.message != nil ? .orange : library.shelf.source.isDrive ? .green : .secondary)
                        .frame(width: 7, height: 7)
                    Text(library.syncing ? "正在刷新…" : "\(library.shelf.source.name) · \(library.books.count) 本书")
                        .lineLimit(1).truncationMode(.middle)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { Task { await library.refresh() } } label: {
                if library.syncing { ProgressView() } else { Image(systemName: "arrow.triangle.2.circlepath") }
            }
            .disabled(library.syncing || !library.ready)
            .accessibilityLabel("同步书架")
            Button { panel = .settings } label: { Image(systemName: "gearshape") }
                .accessibilityLabel("云端与缓存")
                .disabled(!library.ready)
        }
        .buttonStyle(ShelfCircle())
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 13)
    }
}

private struct ShelfCircle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .medium))
            .frame(width: 42, height: 42)
            .background(.white, in: Circle())
            .shadow(color: .black.opacity(0.055), radius: 4, y: 2)
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
    }
}

private struct EmptyShelf: View {
    @Environment(Library.self) private var library
    @Binding var picker: SourcePicker?
    let settings: () -> Void

    var body: some View {
        let hidden = !library.hiddenBooks.isEmpty
        let first = library.shelf.source == .documents
        let drive = DriveAPI.isConfigured
        ScrollView {
            VStack(spacing: 18) {
                ShelfMark().frame(width: 150, height: 117).padding(.bottom, 8)
                Text(hidden ? "书架上的书已全部隐藏" : first ? "连接你的私人有声书架" : "这个目录里还没有书")
                    .font(.title2.bold())
                Text(hidden ? "你可以随时在「云端与缓存」恢复书籍。" :
                        first ? "选择\(drive ? " Google Drive " : "「文件」")中的「电子书」文件夹，听到哪一句，下次就从那里继续。" :
                        "请选择「电子书」目录，或直接选择含有 book.json 的单本书文件夹。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineSpacing(4)
                if hidden {
                    Button("去设置恢复书籍", action: settings)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button { picker = drive ? .drive : .files } label: {
                        Label(drive ? "连接 Google Drive" : "从「文件」选择书架", systemImage: "folder.badge.plus")
                            .font(.headline).frame(maxWidth: .infinity).frame(height: 44)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.primary)
                    .padding(.top, 8)
                    if drive {
                        Button("从「文件」选择书架") { picker = .files }
                            .font(.subheadline.weight(.medium))
                    } else {
                        Button("Google Drive 尚未配置") { picker = .drive }
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: 340)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)
            .padding(.vertical, 46)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .refreshable { await library.refresh() }
    }
}

private struct ShelfMark: View {
    var body: some View {
        ZStack {
            ForEach([-1, 1], id: \.self) { direction in
                RoundedRectangle(cornerRadius: 7)
                    .fill(direction < 0 ? Color(red: 0.97, green: 0.68, blue: 0.41) : Color(red: 0.52, green: 0.75, blue: 0.71))
                    .frame(width: 67, height: 94)
                    .rotationEffect(.degrees(22 * Double(direction)))
                    .offset(x: 29 * CGFloat(direction), y: 9)
            }
            RoundedRectangle(cornerRadius: 7).fill(Color(red: 0.07, green: 0.22, blue: 0.25))
                .frame(width: 77, height: 107)
                .overlay {
                    HStack(spacing: 4) {
                        ForEach([16, 28, 42, 24, 12], id: \.self) { h in
                            Capsule().fill(.white).frame(width: 3.5, height: CGFloat(h))
                        }
                    }
                }
                .shadow(color: .black.opacity(0.14), radius: 7, y: 5)
        }
        .accessibilityHidden(true)
    }
}

#Preview("连接书架") {
    EmptyShelf(picker: .constant(nil), settings: {}).environment(Library())
}
