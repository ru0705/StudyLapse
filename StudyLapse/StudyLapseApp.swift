//
//  StudyLapseApp.swift
//  StudyLapse
//
//  Created by クボタ on 2026/06/08.
//

import SwiftUI
import SwiftData

@main
struct StudyLapseApp: App {
    private let modelContainer: ModelContainer
    @StateObject private var store: StudyStore

    init() {
        do {
            let container = try ModelContainer(
                for: StudySessionRecord.self,
                ActiveStudySessionRecord.self
            )
            modelContainer = container
            _store = StateObject(wrappedValue: StudyStore(modelContext: container.mainContext))
        } catch {
            fatalError("Failed to create SwiftData container: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
        }
        .modelContainer(modelContainer)
    }
}
