import SwiftUI

/// 右クリックメニューの項目の追加・削除・並べ替え
struct ContextMenuSettings: View {
    @ViewState private var scope = MenuScope.selection
    @ViewState private var selected: ContextMenuStore.Entry.ID?
    private var store: ContextMenuStore { ContextMenuStore.shared }

    private var index: Int? { store.entries(scope).firstIndex { $0.id == selected } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(localized("settings.menuScope"), selection: $scope) {
                ForEach(MenuScope.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: scope) { _, _ in selected = nil }
            VStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(store.entries(scope)) { entry in
                        Group {
                            if entry.command == .divider {
                                HStack { line; Text(entry.command.title).font(.caption).foregroundStyle(.secondary); line }
                            } else {
                                Text(entry.command.title)
                            }
                        }
                        .tag(entry.id)
                    }
                    .onMove { store.move(from: $0, to: $1, in: scope) }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                .frame(height: 320)
                .onDeleteCommand(perform: remove)
                controls
            }
            .clipShape(.rect(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.separator))
            Text(localized("settings.menuHelp")).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 460)
    }

    private var line: some View { Rectangle().fill(.separator).frame(height: 1) }

    private var controls: some View {
        HStack(spacing: 0) {
            Menu {
                ForEach(store.unused(scope), id: \.self) { command in
                    Button(command.title) { add(command) }
                }
                if !store.unused(scope).isEmpty { Divider() }
                Button(MenuCommand.divider.title) { add(.divider) }
            } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(width: 26, height: 20)
                .help(localized("settings.menuAdd"))
                .accessibilityLabel(localized("settings.menuAdd"))
            button("minus", help: "settings.menuRemove", disabled: index == nil, action: remove)
            Divider().frame(height: 14)
            button("chevron.up", help: "settings.menuUp", disabled: (index ?? 0) == 0) { move(by: -1) }
            button("chevron.down", help: "settings.menuDown",
                   disabled: index.map { $0 == store.entries(scope).count - 1 } ?? true) { move(by: 1) }
            Spacer()
            Button(localized("settings.menuReset")) { store.reset(scope); selected = nil }
                .controlSize(.small).padding(.trailing, 6)
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
        .background(.quaternary)
    }

    private func button(_ symbol: String, help: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 26, height: 20).contentShape(Rectangle()) }
            .help(localized(help)).accessibilityLabel(localized(help))
            .disabled(disabled)
    }

    private func add(_ command: MenuCommand) { selected = store.add(command, to: scope, after: selected) }

    private func remove() {
        guard let index, let selected else { return }
        store.remove(selected, from: scope)
        let rest = store.entries(scope)
        self.selected = rest.isEmpty ? nil : rest[min(index, rest.count - 1)].id
    }

    private func move(by offset: Int) {
        guard let index else { return }
        store.move(from: [index], to: offset < 0 ? index - 1 : index + 2, in: scope)
    }
}
