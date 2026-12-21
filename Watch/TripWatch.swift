import SwiftUI
import WatchConnectivity

@MainActor @Observable
private final class TripWatchOutbox: NSObject, WCSessionDelegate {
    var status: String?
    private(set) var drafts: [TripWatchDraft] = []
    private let file = TripLocalFile<[TripWatchDraft]>(name: "watch-outbox.json", backgroundDelivery: true)

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate == nil {
            session.delegate = self
            session.activate()
        }
        sendPending()
    }

    func receiveInBackground() async {
        activate()
        let session = WCSession.default
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        repeat {
            do { try await Task.sleep(for: .milliseconds(100)) }
            catch { return }
        } while clock.now < deadline && (session.activationState != .activated || session.hasContentPending)
    }

    func enqueue(_ draft: TripWatchDraft) -> Bool {
        do {
            var next = try file.read() ?? []
            next.append(draft)
            try file.write(next)
            drafts = next
            status = "Ожидает iPhone."
            sendPending()
            return true
        } catch {
            status = "Не удалось сохранить черновик."
            return false
        }
    }

    func sendPending() {
        do { drafts = try file.read() ?? [] }
        catch { status = "Не удалось открыть черновики."; return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isCompanionAppInstalled else { return }
        let inFlight = Set(session.outstandingUserInfoTransfers.compactMap { transfer -> UUID? in
            guard let data = transfer.userInfo[TripWatchDraft.transferKey] as? Data else { return nil }
            return (try? JSONDecoder().decode(TripWatchDraft.self, from: data))?.id
        })
        for draft in drafts {
            guard !inFlight.contains(draft.id), let bytes = try? JSONEncoder().encode(draft) else { continue }
            session.transferUserInfo([TripWatchDraft.transferKey: bytes])
        }
    }

    private func acknowledged(_ id: UUID) {
        do {
            var next = try file.read() ?? []
            next.removeAll { $0.id == id }
            try file.write(next)
            drafts = next
            status = next.isEmpty ? "Откройте гараж на iPhone для проверки." : "Ожидает iPhone."
        } catch { status = "Не удалось обновить очередь." }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let failed = error != nil
        Task { @MainActor in
            if failed { status = "Связь с iPhone недоступна." }
            else { sendPending() }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let value = userInfo[TripWatchDraft.acknowledgementKey] as? String,
              let id = UUID(uuidString: value) else { return }
        Task { @MainActor in acknowledged(id) }
    }
}

@main
struct TripWatchApp: App {
    @State private var outbox = TripWatchOutbox()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    NavigationLink {
                        TripWatchEntry(kind: .fuel, outbox: outbox)
                    } label: {
                        Label("Заправка", systemImage: "fuelpump.fill")
                    }
                    NavigationLink {
                        TripWatchEntry(kind: .mileage, outbox: outbox)
                    } label: {
                        Label("Пробег", systemImage: "gauge.with.dots.needle.50percent")
                    }
                    if !outbox.drafts.isEmpty {
                        Button("Повторить отправку (\(outbox.drafts.count))") { outbox.sendPending() }
                    }
                    if let status = outbox.status { Text(status).font(.footnote) }
                }
                .navigationTitle("Check-in")
            }
            .task { outbox.activate() }
            .onChange(of: phase) { _, phase in if phase == .active { outbox.activate() } }
        }
        .backgroundTask(.watchConnectivity) { await outbox.receiveInBackground() }
    }
}

private struct TripWatchEntry: View {
    @Environment(\.dismiss) private var dismiss
    @State private var odometer = ""
    @State private var amount = ""
    @State private var liters = ""
    @State private var badInput = false
    let kind: TripWatchDraft.Kind
    let outbox: TripWatchOutbox

    var body: some View {
        Form {
            if kind == .fuel {
                TextField("Рубли", text: $amount)
                TextField("Литры", text: $liters)
            }
            TextField(kind == .fuel ? "Одометр, км (если есть)" : "Одометр, км", text: $odometer)
            Button("Отправить на iPhone") {
                guard let draft = TripWatchDraft(kind: kind, odometer: odometer, amount: amount, liters: liters) else {
                    badInput = true
                    return
                }
                if outbox.enqueue(draft) { dismiss() }
            }
            if badInput { Text("Проверьте введённые числа.").font(.footnote) }
            if let status = outbox.status { Text(status).font(.footnote) }
        }
        .navigationTitle(kind == .fuel ? "Заправка" : "Пробег")
    }
}
