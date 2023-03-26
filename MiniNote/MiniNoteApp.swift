//
//  MiniNoteApp.swift
//  MiniNote
//
//  Created by Orlangur on 26.03.2023.
//

import SwiftUI

@main
struct MiniNoteApp: App {
    let persistenceController = PersistenceController.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
        }
    }
}
