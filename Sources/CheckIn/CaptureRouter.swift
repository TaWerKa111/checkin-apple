import AppIntents
import GarageCore
import SwiftUI

/// Routes drafts only. The unlocked window owns the store and confirms every save.
@MainActor @Observable
final class CaptureRouter {
    static let shared = CaptureRouter()
    struct Request: Identifiable {
        let id = UUID()
        let kind: Kind
        let text: String?
        let receipt: Data?
    }
    private(set) var request: Request?
    func send(_ kind: Kind, text: String? = nil, receipt: Data? = nil) {
        request = Request(kind: kind, text: text, receipt: receipt)
    }
    func take() -> Request? {
        defer { request = nil }
        return request
    }
}

struct AddGarageExpense: AppIntent {
    static let title: LocalizedStringResource = "Добавить расход"
    static let description = IntentDescription("Открыть черновик в Check-in. Проверьте автомобиль и подтвердите сохранение.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Описание расхода", requestValueDialog: "Что записать в гараж?")
    var expense: String

    @MainActor
    func perform() async throws -> some IntentResult {
        CaptureRouter.shared.send(.expense, text: String(expense.prefix(2000)))
        return .result()
    }
}

struct AddGarageFuel: AppIntent {
    static let title: LocalizedStringResource = "Записать заправку"
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor
    func perform() async throws -> some IntentResult {
        CaptureRouter.shared.send(.fuel)
        return .result()
    }
}

struct GarageShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddGarageExpense(), phrases: ["Добавь расход в \(.applicationName)"],
                    shortTitle: "Добавить расход", systemImageName: "creditcard")
        AppShortcut(intent: AddGarageFuel(), phrases: ["Запиши заправку в \(.applicationName)"],
                    shortTitle: "Записать заправку", systemImageName: "fuelpump")
    }
}

#if os(macOS)
struct CaptureMenu: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Быстрая запись", systemImage: "car.side.fill").font(.headline)
            TextField("Заправился на 3500, АИ-95", text: $text)
                .textFieldStyle(.roundedBorder).onSubmit { open(.expense) }
            HStack {
                ForEach(Kind.allCases, id: \.self) { kind in
                    Button { open(kind) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: kind.icon).foregroundStyle(kind.color).font(.title2)
                            Text(kind.macName).font(.caption)
                        }.frame(maxWidth: .infinity, minHeight: 46)
                    }.buttonStyle(.plain)
                }
            }
            Divider()
            HStack {
                Button("Открыть гараж") { open(nil) }
                Spacer()
                Button("Проверить") { open(.expense) }
                    .buttonStyle(.borderedProminent).disabled(text.isEmpty)
            }
        }.padding(16).frame(width: 332)
    }

    private func open(_ kind: Kind?) {
        if let kind { CaptureRouter.shared.send(kind, text: text.isEmpty ? nil : String(text.prefix(2000))) }
        text = ""
        dismiss()
        openWindow(id: "garage")
        NSApp.activate()
    }
}
#endif
