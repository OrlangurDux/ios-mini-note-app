//
//  CategoryEditView.swift
//  MiniNote
//
//  Created by Orlangur on 11.05.2024.
//
//  С M3 — пишет в SwiftData синхронно через CategoriesRepository (локально-первая запись
//  + постановка в очередь), сеть напрямую не дёргает.
//

import SwiftUI
import SwiftData

struct CategoryEditView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let existingCategory: Category?
    /// Как в NoteEdit: в detail-колонке RegularShell экран встроен по состоянию, а не
    /// презентован, поэтому dismiss() там ничего не закроет — нужен явный колбэк.
    var onFinish: (() -> Void)?
    @State private var name: String = ""
    @State private var sort: Int = 0
    @State private var parentLocalId: UUID?
    @State private var parentOptions: [CategoryTreeNode] = []

    private var isEditingExisting: Bool { existingCategory != nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if !parentOptions.isEmpty {
                    Picker("Parent category", selection: $parentLocalId) {
                        Text("None").tag(UUID?.none)
                        ForEach(parentOptions) { node in
                            Text(String(repeating: "  ", count: node.depth) + node.category.name)
                                .tag(Optional(node.category.localId))
                        }
                    }
                    .platformPickerStyle()
                }

                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)

                TextField("Sort", value: $sort, formatter: NumberFormatter())
                    .textFieldStyle(.roundedBorder)
                    .numberPadIfAvailable()

                PrimaryButton(title: "Save", isDisabled: name.isEmpty, action: save)
                    .padding(.top, 4)
            }
            .frame(maxWidth: 360)
            .padding()
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(isEditingExisting ? "Edit category" : "New category")
        .onAppear {
            let all = CategoriesRepository(context: modelContext).list()
            // §6.6: исключает саму категорию и всех её потомков — полная защита от циклов.
            parentOptions = CategoryTree.validParentOptions(excluding: existingCategory?.localId, in: all)
            if let existingCategory {
                name = existingCategory.name
                sort = existingCategory.sort
                parentLocalId = existingCategory.parentLocalId
            }
        }
    }

    private func save() {
        let repository = CategoriesRepository(context: modelContext)
        if let existingCategory {
            repository.update(existingCategory, name: name, sort: sort, parentLocalId: parentLocalId)
        } else {
            repository.create(name: name, sort: sort, parentLocalId: parentLocalId)
        }
        if let onFinish {
            onFinish()
        } else {
            dismiss()
        }
    }
}

struct CategoryEditView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            CategoryEditView(existingCategory: nil)
        }
    }
}
