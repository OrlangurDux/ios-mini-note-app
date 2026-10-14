//
//  ServerListView.swift
//  MiniNote
//
//  §6.1 ТЗ: доступно ещё до входа (иконка шестерёнки на экране логина). Сервер по
//  умолчанию — неудаляемый; выбор применяется немедленно и переживает перезапуск.
//

import SwiftUI
import SwiftData

struct ServerListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.presentationMode) private var presentationMode
    @EnvironmentObject var userData: UserData
    @Query(sort: \Server.name) private var servers: [Server]
    @State private var activeServerId: String?
    @State private var isAddingServer = false
    @State private var editingServer: Server?

    private var repository: ServerRepository { ServerRepository(context: modelContext) }

    var body: some View {
        List {
            ForEach(servers) { server in
                HStack {
                    Button {
                        Task { await activate(server) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(server.name)
                                Text(server.baseUrl)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if server.id.uuidString == activeServerId {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    // §6.1: «иконкой удаления» — видимая кнопка, не только swipe (на Mac со
                    // мышью строку списка почти нечем «смахнуть», в отличие от iOS/iPadOS).
                    if !server.isDefault {
                        Button {
                            editingServer = server
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Edit")

                        Button(role: .destructive) {
                            Task { await delete(server) }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                        .accessibilityLabel("Delete")
                    }
                }
                .swipeActions(edge: .trailing) {
                    if !server.isDefault {
                        Button(role: .destructive) {
                            Task { await delete(server) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        Button {
                            editingServer = server
                        } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        .tint(.accentColor)
                    }
                }
                .contextMenu {
                    if !server.isDefault {
                        Button {
                            editingServer = server
                        } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            Task { await delete(server) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("Servers")
        .toolbar {
            ToolbarItem {
                Button {
                    isAddingServer = true
                } label: {
                    Label("Add server", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $isAddingServer) {
            ServerEditView { name, url in
                repository.add(name: name, baseUrl: url)
            }
        }
        .sheet(item: $editingServer) { server in
            ServerEditView(server: server) { name, url in
                Task {
                    await repository.update(server, name: name, baseUrl: url)
                    if server.id.uuidString == activeServerId {
                        userData.apiServer = url
                    }
                }
            }
        }
        .task {
            await repository.bootstrap()
            activeServerId = repository.activeServer().id.uuidString
        }
    }

    private func activate(_ server: Server) async {
        await repository.setActive(server)
        activeServerId = server.id.uuidString
        userData.apiServer = server.baseUrl
    }

    private func delete(_ server: Server) async {
        await repository.delete(server)
        activeServerId = repository.activeServer().id.uuidString
        userData.apiServer = repository.activeServer().baseUrl
    }
}

struct ServerEditView: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var name: String = ""
    @State private var baseUrl: String = ""
    @State private var isChecking = false
    @State private var unreachableWarning: String?
    @State private var addressError: LocalizedStringKey?
    private let existingServer: Server?
    let onSave: (String, String) -> Void
    private let versionRepository = VersionRepository()

    /// Добавление нового сервера.
    init(onSave: @escaping (String, String) -> Void) {
        self.existingServer = nil
        self.onSave = onSave
    }

    /// Правка пользовательского сервера (§6.1): та же форма, поля предзаполнены.
    init(server: Server, onSave: @escaping (String, String) -> Void) {
        self.existingServer = server
        self.onSave = onSave
        _name = State(initialValue: server.name)
        _baseUrl = State(initialValue: server.baseUrl)
    }

    private var isSaveDisabled: Bool {
        name.isEmpty || baseUrl.isEmpty || isChecking
    }

    private var saveTitle: LocalizedStringKey {
        unreachableWarning == nil ? "Save" : "Add anyway"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    TextField("Name", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .disabledAutoCapitalization()

                    TextField("Address (https://…)", text: $baseUrl, prompt: Text(AppConfig.addressPlaceholder))
                        .textFieldStyle(.roundedBorder)
                        .disabledAutoCapitalization()
                        .autocorrectionDisabled(true)
                        .onChange(of: baseUrl) { _, _ in
                            unreachableWarning = nil
                            addressError = nil
                        }

                    if let addressError {
                        Text(addressError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if isChecking {
                        ProgressView()
                    } else if let unreachableWarning {
                        Text(unreachableWarning)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    PrimaryButton(title: saveTitle, isDisabled: isSaveDisabled, action: attemptSave)
                }
                .frame(maxWidth: 360)
                .padding()
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(existingServer == nil ? "New server" : "Edit server")
            .toolbar {
                ToolbarItem {
                    Button("Cancel") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
    }

    /// §4: GET /version — «health-check при добавлении сервера». Информативно, не блокирует:
    /// первый тап при недоступном адресе показывает предупреждение и меняет кнопку на «всё
    /// равно добавить», второй тап сохраняет без повторной проверки (dev-сервер может быть
    /// временно офлайн — см. §9 про самостоятельно выбираемый адрес).
    private func attemptSave() {
        // §6.1: проверка адреса одна на добавление и правку — http:// в Release отклоняется,
        // адрес без схемы получает https://, служебный /api/v1 отбрасывается.
        switch ServerAddress.normalize(baseUrl) {
        case .failure(.httpNotAllowed):
            addressError = "Only HTTPS addresses are allowed"
            return
        case .failure:
            addressError = "Enter a valid server address"
            return
        case .success(let normalized):
            baseUrl = normalized
        }
        guard unreachableWarning == nil else {
            commitSave()
            return
        }
        isChecking = true
        Task {
            let reachable = await versionRepository.check(baseUrl: baseUrl)
            isChecking = false
            if reachable {
                commitSave()
            } else {
                unreachableWarning = String(localized: "Could not reach this server")
            }
        }
    }

    private func commitSave() {
        onSave(name, baseUrl)
        presentationMode.wrappedValue.dismiss()
    }
}

struct ServerListView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            ServerListView()
        }
        .environmentObject(UserData())
        .modelContainer(for: [Server.self], inMemory: true)
    }
}
