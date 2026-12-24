import SwiftUI

@main
struct LineCueApp: App {
    @State private var library = Library()
    @State private var playback = Playback()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ShelfView()
                .environment(library)
                .environment(playback)
                .task { await library.start(playback) }
                .onOpenURL { _ = DriveAPI.handle($0) }
                .onChange(of: scenePhase) { if scenePhase != .active { playback.saveProgress() } }
        }
    }
}

extension View {
    func libraryAlerts(_ library: Library) -> some View {
        alert("随句", isPresented: Binding(get: { library.errorMessage != nil }, set: {
            if !$0 { library.errorMessage = nil }
        })) {
            Button("好", role: .cancel) { library.errorMessage = nil }
        } message: { Text(library.errorMessage ?? "") }
        .confirmationDialog("清理缓存将停止播放，保留原文件和收听进度。",
            isPresented: Binding(get: { library.pendingRemoval != nil }, set: {
                if !$0 { library.pendingRemoval = nil }
            }), titleVisibility: .visible, presenting: library.pendingRemoval
        ) { book in
            Button("停止播放并清理《\(book.title)》缓存", role: .destructive) {
                if library.isCached(book) { library.toggleCache(book, confirmed: true) }
            }
        }
    }
}
