//
//  SyncScheduler.swift
//  MiniNote
//
//  Триггеры синхронизации (§7.2): оппортунистически после каждой локальной записи (вызывают
//  сами репозитории), по восстановлению сети, явно после логина, периодический бэкстоп —
//  best-effort, не гарантированный таймер (платформенное отличие от Android, см. §12 ТЗ).
//

import Foundation
import SwiftData
import Network

#if os(iOS)
import BackgroundTasks
#endif

@MainActor
final class SyncScheduler: ObservableObject {
    static let shared = SyncScheduler()
    private init() {}

    @Published private(set) var isOnline = true

    private var context: ModelContext?
    private weak var userData: UserData?
    private var pathMonitor: NWPathMonitor?
    private static let backgroundTaskIdentifier = "link.orlangur.MiniNote.sync"

    func configure(context: ModelContext, userData: UserData) {
        self.context = context
        self.userData = userData
        startNetworkMonitoring()
        #if os(iOS)
        registerBackgroundTask()
        #elseif os(macOS)
        scheduleBackgroundActivity()
        #endif
    }

    /// UI-тесты передают -disableAutoSync: автоматические триггеры выключаются, чтобы
    /// тест мог детерминированно управлять моментом синка вручную (syncNow остаётся
    /// рабочим) — иначе pull-цикл в непредсказуемый момент смержит серверное состояние
    /// и сценарий конфликта §7.3 невоспроизводим по таймингам.
    private var autoSyncDisabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-disableAutoSync")
    }

    func triggerOpportunistic() {
        guard !autoSyncDisabled else { return }
        run()
    }

    /// Для pull-to-refresh: тот же полный цикл (отправка очереди → pull → избранное), но с
    /// ожиданием завершения, чтобы индикатор обновления снимался по факту окончания синка.
    func syncNow() async {
        guard let context else { return }
        await SyncEngine.shared.runFullCycle(context: context, userData: userData)
    }

    func triggerAfterLogin() {
        guard !autoSyncDisabled else { return }
        run()
    }

    private func run() {
        guard let context else { return }
        Task { @MainActor in
            await SyncEngine.shared.runFullCycle(context: context, userData: userData)
        }
    }

    private func startNetworkMonitoring() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = !self.isOnline
                self.isOnline = path.status == .satisfied
                if wasOffline && self.isOnline {
                    self.triggerOpportunistic() // §7.2: восстановление сети
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "link.orlangur.MiniNote.NetworkMonitor"))
        pathMonitor = monitor
    }

#if os(iOS)
    /// Требует включённой capability Background Modes → Background fetch в Signing & Capabilities
    /// (BGTaskSchedulerPermittedIdentifiers в Info.plist) — не гарантированный таймер, лучшее из возможного.
    private func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.backgroundTaskIdentifier, using: nil) { [weak self] task in
            self?.handleBackgroundTask(task as! BGAppRefreshTask)
        }
        scheduleNextBackgroundTask()
    }

    private func scheduleNextBackgroundTask() {
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Типичная причина — отсутствие BGTaskSchedulerPermittedIdentifiers/UIBackgroundModes
            // в Info.plist (сейчас добавлены) либо запуск в симуляторе. Молча проглатывать нельзя:
            // именно так фоновый синк был мёртв незаметно.
            NSLog("SyncScheduler: BGAppRefreshTask submit failed: \(error.localizedDescription)")
        }
    }

    private func handleBackgroundTask(_ task: BGAppRefreshTask) {
        scheduleNextBackgroundTask() // планируем следующий запуск независимо от исхода этого
        guard let context else {
            task.setTaskCompleted(success: false)
            return
        }
        let operation = Task { @MainActor in
            await SyncEngine.shared.runFullCycle(context: context, userData: userData)
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            operation.cancel()
        }
    }
#endif

#if os(macOS)
    private func scheduleBackgroundActivity() {
        let activity = NSBackgroundActivityScheduler(identifier: Self.backgroundTaskIdentifier)
        activity.repeats = true
        activity.interval = 15 * 60
        activity.tolerance = 5 * 60
        activity.schedule { [weak self] completion in
            Task { @MainActor in
                guard let self, let context = self.context else {
                    completion(.finished)
                    return
                }
                await SyncEngine.shared.runFullCycle(context: context, userData: self.userData)
                completion(.finished)
            }
        }
    }
#endif
}
