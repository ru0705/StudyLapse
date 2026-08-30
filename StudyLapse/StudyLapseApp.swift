//
//  StudyLapseApp.swift
//  StudyLapse
//
//  Created by クボタ on 2026/06/08.
//

import SwiftUI
import SwiftData

struct AppEnvironment {
    let isDemo: Bool

    static let current = AppEnvironment(
        isDemo: {
            #if DEMO
            true
            #else
            false
            #endif
        }()
    )
}

@main
struct StudyLapseApp: App {
    private let modelContainer: ModelContainer
    private let persistenceRecoveryMessage: String?
    @State private var store: StudyStore

    init() {
        let environment = AppEnvironment.current
        do {
            let configuration = environment.isDemo
                ? ModelConfiguration("StudyLapseDemo")
                : ModelConfiguration()
            let container = try ModelContainer(
                for: StudySessionRecord.self,
                ActiveStudySessionRecord.self,
                configurations: configuration
            )
            modelContainer = container
            persistenceRecoveryMessage = nil
            UserDefaults.standard.removeObject(forKey: "StudyLapse.persistenceRecoveryMessage")
            _store = State(initialValue: StudyStore(modelContext: container.mainContext, environment: environment))
        } catch {
            let message = "端末内の記録を保護するため、データベースを開けませんでした。アプリを終了して再度開いてください。解決しない場合は、記録を削除する前にサポートへ連絡してください。"
            UserDefaults.standard.set(error.localizedDescription, forKey: "StudyLapse.persistenceRecoveryMessage")

            // Never delete the persistent store after a migration failure.
            let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
            let fallbackContainer = try! ModelContainer(
                for: StudySessionRecord.self,
                ActiveStudySessionRecord.self,
                configurations: configuration
            )
            modelContainer = fallbackContainer
            persistenceRecoveryMessage = message
            _store = State(initialValue: StudyStore(modelContext: fallbackContainer.mainContext, environment: environment))
        }
    }

    var body: some Scene {
        WindowGroup {
            if let persistenceRecoveryMessage {
                PersistenceRecoveryView(message: persistenceRecoveryMessage)
            } else {
                ContentView()
                    .environment(store)
            }
        }
        .modelContainer(modelContainer)
    }
}

private struct PersistenceRecoveryView: View {
    let message: String

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(.red)
            Text("記録を安全に復旧中です")
                .font(.title2.bold())
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text("この画面では既存データを削除しません。")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(28)
    }
}
