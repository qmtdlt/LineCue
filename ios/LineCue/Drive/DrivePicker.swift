import GoogleSignIn
import SwiftUI

struct DrivePicker: View {
    let select: (String, String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var account: DriveAccount?
    @State private var busy = false
    @State private var message: String?
    @State private var path: [DriveNode] = []

    private let root = DriveNode(id: "root", name: "我的云端硬盘", isFolder: true, size: nil, version: "")

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let account {
                    DriveFolder(folder: root, account: account, choose: choose, onSwitch: {
                        self.account = nil
                    })
                    .navigationDestination(for: DriveNode.self) { folder in
                        DriveFolder(folder: folder, account: account, choose: choose)
                    }
                } else {
                    login
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .task {
            if DriveAPI.isConfigured { await connect(interactive: false) }
        }
    }

    private var login: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 52, weight: .light))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("连接 Google Drive").font(.title2.bold())
                Text("登录后，选择存放有声书的「电子书」文件夹。每本书应放在一个单独的子文件夹里。")
                Text("Google 的只读授权允许查看和下载你能访问的所有云盘文件。随句只会列出目录、读取所选书架的资源，不会修改或删除云端文件。")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let message {
                    Text(message).font(.callout).foregroundStyle(.red)
                }
                if !DriveAPI.isConfigured {
                    Text(DriveError.configuration.localizedDescription)
                        .font(.callout).foregroundStyle(.secondary)
                }
                if busy {
                    ProgressView("正在连接…")
                } else {
                    GoogleLoginButton { Task { await connect(interactive: true) } }
                        .frame(maxWidth: 312).frame(height: 48)
                        .disabled(!DriveAPI.isConfigured)
                        .opacity(DriveAPI.isConfigured ? 1 : 0.45)
                }
            }
            .multilineTextAlignment(.center)
            .padding(28)
        }
    }

    private func connect(interactive: Bool) async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            if interactive {
                account = try await DriveAPI.signIn()
            } else {
                account = try await DriveAPI.previousAccount()
            }
        } catch is CancellationError {
            return
        } catch {
            message = error.localizedDescription
        }
    }

    private func choose(_ folder: DriveNode) {
        guard let account else { return }
        select(folder.id, folder.name, account.id)
        dismiss()
    }
}

private struct GoogleLoginButton: UIViewRepresentable {
    let action: () -> Void

    func makeUIView(context: Context) -> GIDSignInButton {
        let button = GIDSignInButton()
        button.style = .wide
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    func updateUIView(_ button: GIDSignInButton, context: Context) {
        button.isEnabled = context.environment.isEnabled
    }
}

private struct DriveFolder: View {
    let folder: DriveNode
    let account: DriveAccount
    let choose: (DriveNode) -> Void
    var onSwitch: (() -> Void)?
    @State private var folders: [DriveNode] = []
    @State private var hasManifest = false
    @State private var message: String?
    @State private var loading = true

    var body: some View {
        List {
            if let onSwitch {
                Section {
                    HStack {
                        Text(account.email ?? "已登录 Google").lineLimit(1)
                        Spacer()
                        Button("切换账号", action: onSwitch)
                    }.font(.subheadline)
                }
            }
            Section {
                if loading {
                    ProgressView("正在读取目录…")
                } else if let message {
                    Text(message).foregroundStyle(.secondary)
                    Button("重试") { Task { await refresh() } }
                } else if folders.isEmpty {
                    Text("这里没有子文件夹").foregroundStyle(.secondary)
                } else {
                    ForEach(folders) { node in
                        NavigationLink(value: node) {
                            Label(node.name, systemImage: "folder.fill")
                        }
                    }
                }
            } header: {
                Text(hasManifest
                     ? "将此目录设为书架只会显示这一本书。要同步多本书，请返回上一级。"
                     : "打开存放整套书架的目录，例如「电子书」")
            } footer: {
                Text("列表只显示文件夹，不显示文件或快捷方式。")
            }
        }
        .navigationTitle(folder.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("刷新", systemImage: "arrow.clockwise") { Task { await refresh() } }
                    .disabled(loading)
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                choose(folder)
            } label: {
                Text("将「\(folder.name)」设为书架").lineLimit(2).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(loading || message != nil)
            .padding()
            .background(.bar)
        }
        .task { await refresh() }
    }

    private func refresh() async {
        loading = true
        message = nil
        hasManifest = false
        defer { loading = false }
        do {
            let items = try await DriveAPI.children(of: folder.id, accountID: account.id)
            hasManifest = items.contains { !$0.isFolder && $0.name == "book.json" }
            folders = items.filter(\.isFolder).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }
}
