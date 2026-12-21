#if os(iOS)
import GarageCore
import SwiftUI
import WatchConnectivity

@MainActor @Observable
final class TripWatchInbox: NSObject, WCSessionDelegate {
    static let shared = TripWatchInbox()
    private let file = TripLocalFile<TripWatchQueue>(name: "watch-inbox.json", backgroundDelivery: true)
    private(set) var queue = TripWatchQueue()
    private var started = false

    func activate() {
        guard WCSession.isSupported(), !started else { return }
        started = true
        reload()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func reload() {
        if let saved = try? file.read() { queue = saved }
    }

    func resolve(_ id: UUID) throws {
        var next = try file.read() ?? TripWatchQueue()
        next.resolve(id)
        try file.write(next)
        queue = next
    }

    private func receive(_ draft: TripWatchDraft) {
        do {
            let saved = try file.read() ?? TripWatchQueue()
            var next = saved
            next.receive(draft)
            guard next.canAcknowledge(draft) else { return }
            if next != saved { try file.write(next) }
            queue = next
            let session = WCSession.default
            guard session.activationState == .activated, session.isPaired else { return }
            session.transferUserInfo([TripWatchDraft.acknowledgementKey: draft.id.uuidString])
        } catch {
            // The Watch retains its draft and can retry when storage is available.
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let bytes = userInfo[TripWatchDraft.transferKey] as? Data, bytes.count <= 2048,
              let draft = try? JSONDecoder().decode(TripWatchDraft.self, from: bytes) else { return }
        Task { @MainActor in self.receive(draft) }
    }
}

extension View {
    func tripWatchReview(garage: Garage) -> some View {
        modifier(TripWatchReviewModifier(garage: garage))
    }
}

private struct TripWatchReviewModifier: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @State private var reviewing = false
    let garage: Garage

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top, spacing: 0) {
            let count = TripWatchInbox.shared.queue.pending.count
            if count > 0, garage.store != nil {
                Button {
                    reviewing = true
                } label: {
                    Label("Записи с Apple Watch: \(count)", systemImage: "applewatch")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .background(.regularMaterial)
            }
        }
        .sheet(isPresented: $reviewing) { TripWatchReview(garage: garage) }
        .task { TripWatchInbox.shared.reload() }
        .onChange(of: phase) { _, phase in
            if phase == .active { TripWatchInbox.shared.reload() }
        }
    }
}

private struct TripWatchReview: View {
    @Environment(\.dismiss) private var dismiss
    @State private var carID: UUID?
    @State private var failure: String?
    @State private var confirmingDiscard = false
    let garage: Garage

    var body: some View {
        NavigationStack {
            Form {
                if let draft = TripWatchInbox.shared.queue.pending.first {
                    Section(draft.kind == .fuel ? "Заправка" : "Пробег") {
                        LabeledContent("Дата", value: draft.date.formatted(date: .abbreviated, time: .shortened))
                        if let kopecks = draft.kopecks { LabeledContent("Сумма", value: money(kopecks)) }
                        if let volume = draft.milliliters {
                            LabeledContent("Литры", value: (Decimal(volume) / 1000).formatted())
                        }
                        if let km = draft.odometer { LabeledContent("Одометр", value: "\(km) км") }
                    }
                    if garage.data.entries.contains(where: { $0.id == draft.id }) {
                        Button("Убрать уже сохранённый черновик") { resolve(draft) }
                    } else {
                        Picker("Автомобиль", selection: $carID) {
                            Text("Выберите автомобиль").tag(nil as UUID?)
                            ForEach(garage.data.cars) { car in Text(car.name).tag(Optional(car.id)) }
                        }
                        Button("Сохранить в журнал") { save(draft) }
                            .disabled(carID == nil || garage.loading)
                        Button("Удалить черновик", role: .destructive) { confirmingDiscard = true }
                            .confirmationDialog("Удалить черновик с Apple Watch?", isPresented: $confirmingDiscard) {
                                Button("Удалить", role: .destructive) { resolve(draft) }
                            }
                    }
                } else {
                    ContentUnavailableView("Все записи проверены", systemImage: "checkmark.circle")
                }
            }
            .navigationTitle("Apple Watch")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .alert("Apple Watch", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("ОК") { failure = nil }
            } message: { Text(failure ?? "") }
        }
    }

    private func save(_ draft: TripWatchDraft) {
        guard let carID, garage.data.cars.contains(where: { $0.id == carID }) else { return }
        do {
            if !garage.data.entries.contains(where: { $0.id == draft.id }) {
                var next = garage.data
                next.entries.append(try draft.entry(carID: carID))
                try garage.save(next)
            }
            resolve(draft)
        } catch { failure = error.localizedDescription }
    }

    private func resolve(_ draft: TripWatchDraft) {
        do {
            try TripWatchInbox.shared.resolve(draft.id)
            carID = nil
        } catch { failure = "Не удалось обновить список черновиков." }
    }
}
#endif
