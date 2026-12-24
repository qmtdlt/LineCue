import SwiftUI
import UniformTypeIdentifiers

enum SourcePicker { case drive, files }

extension View {
    func sourcePicker(_ selection: Binding<SourcePicker?>) -> some View {
        modifier(SourcePickerModifier(picker: selection))
    }
}

private struct SourcePickerModifier: ViewModifier {
    @Environment(Library.self) private var library
    @Binding var picker: SourcePicker?

    private func show(_ source: SourcePicker) -> Binding<Bool> {
        Binding(get: { picker == source }, set: { if !$0 && picker == source { picker = nil } })
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: show(.drive)) {
                DrivePicker { id, name, account in
                    Task { await library.refresh(from: .drive(folderID: id, name: name, accountID: account)) }
                }
            }
            .fileImporter(isPresented: show(.files), allowedContentTypes: [.folder]) { result in
                do {
                    let source = try ShelfSource.folder(result.get())
                    Task { await library.refresh(from: source) }
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            }
    }
}

struct SettingsView: View {
    @Environment(Library.self) private var library
    @Environment(Playback.self) private var player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("showTranscript") private var showTranscript = false
    @State private var picker: SourcePicker?
    @State private var clearing = false

    var body: some View {
        NavigationStack {
            List {
                sources
                downloads
                if !library.hiddenBooks.isEmpty {
                    Section {
                        ForEach(library.hiddenBooks) { book in
                            HStack {
                                Text(book.title)
                                Spacer()
                                Button("恢复") { library.restore(book) }.buttonStyle(.borderless)
                            }
                        }
                    } header: {
                        Text("已从书架移除")
                    } footer: {
                        Text("隐藏只对本机生效，原文件和收听进度都会保留。")
                    }
                }
                Section("播放器") {
                    LabeledContent("显示模式", value: showTranscript ? "动态原文" : "封面")
                    LabeledContent("播放倍速", value: "\(String(player.speed))×")
                }
            }
            .navigationTitle("云端与缓存")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .sourcePicker($picker)
        .task { await library.updateUsage() }
        .confirmationDialog("将停止播放并清理所有目录的本机下载和临时音频，原文件及进度会保留。",
                            isPresented: $clearing, titleVisibility: .visible) {
            Button("清理全部缓存", role: .destructive) { Task { await library.clearDownloads() } }
        }
    }

    private var sources: some View {
        Section {
            VStack(alignment: .leading, spacing: 5) {
                Text(library.shelf.source.name).fontWeight(.medium)
                if let updated = library.shelf.updated {
                    Text("上次同步 \(updated.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if library.syncing {
                ProgressView("正在同步书架…")
            } else {
                Button("立即同步", systemImage: "arrow.triangle.2.circlepath") { Task { await library.refresh() } }
            }
            Button(library.shelf.source.isDrive ? "更换 Google Drive 目录" : "连接 Google Drive",
                   systemImage: "cloud") { picker = .drive }
            Button("从「文件」选择书架", systemImage: "folder") { picker = .files }
            if ShelfSource.sampleURL != nil && library.shelf.source != .samples {
                Button("试听样书", systemImage: "headphones") { Task { await library.refresh(from: .samples) } }
            }
            if library.shelf.source != .documents {
                Button(library.shelf.source.isDrive ? "断开 Google Drive，返回本机" : "返回本机书架",
                       role: .destructive) {
                    Task { await library.refresh(from: .documents) }
                }
            }
            if let message = library.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("书籍来源")
        } footer: {
            Text("也可以把整本书的文件夹放进「我的 iPhone」中的「随句」，再刷新本机书架。")
        }
        .disabled(library.syncing)
    }

    private var downloads: some View {
        Section {
            LabeledContent("已用空间", value: bytes(library.usage))
            ForEach(library.shelf.entries, id: \.book.id) { entry in
                let book = entry.book
                let cached = library.isCached(book)
                let progress = library.downloads[book.id]
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title).lineLimit(1)
                        HStack {
                            Text(cached || progress != nil ? library.cacheLabel(for: book) : "未缓存整本")
                            if entry.audioBytes > 0 { Text(bytes(entry.audioBytes)) }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(progress != nil ? "取消" : cached ? "清理" : "下载") { library.toggleCache(book) }
                        .buttonStyle(.borderless).tint(cached ? .red : .accentColor)
                        .disabled(cached && player.book?.id == book.id && player.isLoading)
                }
            }
            if library.usage > 0 {
                Button("清理全部缓存", role: .destructive) { clearing = true }
            }
        } header: {
            Text("本机离线缓存")
        } footer: {
            Text("选择下载可离线听完整本书。已用空间包含其他目录的下载和按章播放产生的临时文件。")
        }
    }

    private func bytes(_ size: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}
