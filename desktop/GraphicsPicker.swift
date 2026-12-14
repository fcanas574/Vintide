import SwiftUI

struct GraphicsTarget: Identifiable {
    let space: String
    var suggested: GraphicsLayer? = nil
    var id: String { space }
}

struct GraphicsPicker: View {
    @Environment(\.locale) private var locale
    let space: String
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection: GraphicsLayer
    @State private var operation: Task<Void, Never>?
    @State private var transfer: URLSessionTask?
    @State private var status = localized("Preparing graphics…")
    @State private var failure: String?

    init(space: String, suggested: GraphicsLayer? = nil, saved: @escaping () -> Void) {
        self.space = space
        self.saved = saved
        _selection = State(initialValue: suggested ?? GraphicsStore.selected(space))
    }

    private func size(_ layer: GraphicsLayer) -> String {
        if !layer.available { return localized("Unavailable") }
        if GraphicsStore.selected(space) == layer && GraphicsStore.ready(layer) { return localized("Current") }
        if GraphicsStore.ready(layer) { return localized("Ready") }
        return layer.downloadSize
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(localized("Graphics for %@", Launcher.spaceTitle(space))).font(.title2.bold()).lineLimit(1)
            Text("This applies to every game in the space. Fully quit the game and its launcher, then reopen them for the change to take effect.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 5) {
                ForEach(GraphicsLayer.allCases) { layer in
                    Button {
                        selection = layer
                        failure = nil
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: selection == layer ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(selection == layer ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(layer.rawValue).font(.headline)
                                Text(layer.description).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Text(size(layer)).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(11).background(.teal.opacity(layer == selection ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!layer.available || operation != nil)
                }
            }
            if selection == .d3dMetal {
                Link("Review Apple’s Game Porting Toolkit license ↗",
                     destination: URL(string: "https://github.com/user-attachments/files/23971305/License.pdf")!)
            }
            if let failure { Text(failure).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if operation != nil {
                if let transfer { TransferProgress(title: status, task: transfer) }
                else { HStack { ProgressView().controlSize(.small); Text(status) } }
            }
            HStack {
                Button("Cancel") { operation?.cancel(); transfer?.cancel(); dismiss() }
                    .keyboardShortcut(.cancelAction).actionStyle()
                Spacer()
                Button(GraphicsStore.ready(selection) ? localized("Apply") : localized("Download & Apply")) { apply() }
                    .actionStyle(primary: true).keyboardShortcut(.defaultAction)
                    .disabled(operation != nil || !selection.available ||
                              (GraphicsStore.selected(space) == selection && GraphicsStore.ready(selection)))
            }
        }.padding(24).frame(width: 480).interactiveDismissDisabled(operation != nil)
    }

    private func apply() {
        failure = nil
        operation = Task {
            defer { operation = nil; transfer = nil }
            do {
                try await GraphicsStore.set(selection, for: space) { message, task in
                    Task { @MainActor in status = message; transfer = task }
                }
                saved()
                dismiss()
            } catch {
                if !Task.isCancelled { failure = localized("Graphics unchanged. %@", error.localizedDescription) }
            }
        }
    }
}
