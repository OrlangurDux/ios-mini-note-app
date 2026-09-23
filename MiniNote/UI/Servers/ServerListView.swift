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
                        Button(role: .destructive) {
                            Task { await delete(server) }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    }
                }
                .swipeActions(edge: .trailing) {
                    if !server.isDefault {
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
    let onSave: (String, String) -> Void
    private let versionRepository = VersionRepository()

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

                    TextField("Address (https://…)", text: $baseUrl)
                        .textFieldStyle(.roundedBorder)
                        .disabledAutoCapitalization()
                        .autocorrectionDisabled(true)
                        .onChange(of: baseUrl) { _, _ in unreachableWarning = nil }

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
            .navigationTitle("New server")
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
