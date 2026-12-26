#if PRO_ENABLED
import SwiftUI
import GarageCore

struct ProView: View {
    @MainActor private static var applying = false

    @MainActor static func disconnectAll(_ garage: Garage) throws {
        guard !applying else { throw GarageError("Дождитесь завершения синхронизации.") }
        try garage.replaceBindings(nil)
    }

    let car: Car
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss

    @AppStorage(ProAPI.customOriginDefaultsKey) private var customServerText = ""
    @State private var login: ProLogin?
    @State private var api: ProAPI?
    @State private var user: ProAPI.User?
    @State private var access: ProAPI.Access?
    @State private var cars: [ProAPI.RemoteCar] = []
    @State private var chosen: Int64?
    @State private var syncDeletions = false
    @State private var preview: Preview?
    @State private var skippedUploads: Set<UUID> = []
    @State private var family: ProAPI.Family?
    @State private var dossierURL: URL?
    @State private var workshopURL: URL?
    @State private var workshopExpires: String?
    @State private var shareIncludeCosts = false
    @State private var calendarState: ProAPI.CalendarFeedState?
    @State private var calendarURL: URL?
    @State private var confirmingCalendarRotate = false
    @State private var code = ""
    @State private var issued: URL?
    @State private var issueKeys: [Int64: UUID] = [:]
    @State private var pending: Action?
    @State private var busy = false
    @State private var restoreFailed = false
    @State private var message = ""

    private struct Preview {
        let scope: ProScope
        let entries: [Entry]
        let remote: [ProRemoteRecord]
        let plan: ProPlan
    }

    private enum Action {
        case sync, addCar, issue, revokeInvite(Int64), revokeMember(Int64), redeem
    }

    private var activeOrigin: URL {
        (try? ProAPI.validatedOrigin(customServerText)) ?? ProAPI.origin
    }

    private var remoteCar: ProAPI.RemoteCar? { cars.first { $0.id == chosen } }
    private var offlineReady: Bool { !garage.cloud && !garage.loading && garage.store != nil }

    var body: some View {
        NavigationStack {
            Form {
                if !offlineReady {
                    Section {
                        Text("Для Pro нужен локальный гараж. Отключите синхронизацию iCloud в настройках хранения.")
                    }
                } else if let user {
                    accountSection(user)
                    if !cars.isEmpty { syncSection }
                    if access?.pro == true, access?.writable == true, !cars.contains(where: { $0.owner && $0.name == car.name }) {
                        Section {
                            Button("Создать на сервере «\(car.name)»") { pending = .addCar }
                            Text("Передаётся только название машины. После создания выберите записи для синхронизации.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if access?.pro != true, !cars.contains(where: { !$0.owner }) {
                        Section { Text("Синхронизация доступна участникам Pro и семейным редакторам.") }
                    }
                    familySection
                    sharingAndCalendarSection
                } else {
                    Section("Сервер Check-in") {
                        Text("По умолчанию используется drivein.dadg.ru. Вы также можете указать адрес своего self-hosted сервера Check-in.")
                        TextField("Адрес сервера (необязательно)", text: $customServerText, prompt: Text(ProAPI.origin.absoluteString))
                        if restoreFailed {
                            Button("Повторить подключение") { restoreSession() }
                            Button("Забыть сеанс на устройстве", role: .destructive) {
                                run {
                                    await ProSessions.shared.forgetSavedSession()
                                    restoreFailed = false
                                    message = "Сеанс удалён с устройства. Локальные записи сохранены."
                                }
                            }
                        }
                        Button("Подключиться через DADG ID") { startLogin(.dadg) }
                        Button("Подключиться через Telegram") { startLogin(.telegram) }
                        Link("Открыть подписку Pro", destination: activeOrigin.appending(path: "api/v1/access/subscribe"))
                    }
                }
                if busy { ProgressView() }
                if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            }
            .formStyle(.grouped)
            .disabled(busy)
            .navigationTitle("Check-in Pro")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Готово") { dismiss() }.disabled(busy) } }
            .confirmationDialog("Подтвердить действие", isPresented: Binding(
                get: { pending != nil },
                set: { if !$0 { pending = nil } }
            ), titleVisibility: .visible, presenting: pending) { action in
                Button(actionTitle(action), role: destructive(action) ? .destructive : nil) {
                    run { try await perform(action) }
                }
                Button("Отмена", role: .cancel) {}
            } message: { action in
                if case .sync = action {
                    Text("Записи будут переданы между «\(car.name)» и «\(remoteCar?.name ?? "")» на сервере Check-in.")
                }
            }
            .sheet(isPresented: Binding(get: { login != nil }, set: { if !$0 { login = nil } })) {
                if let login {
                    VStack(spacing: 12) {
                        ProLoginPage(login: login)
                            .frame(minWidth: 300, minHeight: 420)
                        if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                        HStack {
                            Button("Отмена") { self.login = nil }
                            Button("Проверить вход") { run { try await completeLogin(login) } }
                        }.padding()
                    }
                    .disabled(busy)
                    .interactiveDismissDisabled(busy)
                }
            }
            .onChange(of: chosen) {
                preview = nil; issued = nil; skippedUploads = []
                dossierURL = nil; workshopURL = nil; workshopExpires = nil
            }
            .onChange(of: offlineReady, initial: true) {
                if offlineReady { restoreSession() } else { clearAccount() }
            }
        }
        .interactiveDismissDisabled(busy)
        .onDisappear { garage.proTask?.cancel() }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 620, minHeight: 500)
        #endif
    }

    private func accountSection(_ user: ProAPI.User) -> some View {
        Section("Аккаунт") {
            Text(user.displayName)
            if access?.canSubscribe == true, access?.pro != true {
                Link("Открыть подписку Pro", destination: ProAPI.origin.appending(path: "api/v1/access/subscribe"))
            }
            Button("Проверить доступ") {
                run {
                    guard let api else { return }
                    try await updateAccount(api, session: api.refresh(), expected: user.id)
                }
            }
            Button("Войти заново через DADG ID") { startLogin(.dadg) }
            Button("Войти заново через Telegram") { startLogin(.telegram) }
            Button("Отключиться", role: .destructive) {
                run {
                    let previous = api
                    clearAccount()
                    try await previous?.logout()
                    message = "Сеанс отключён. Локальные записи сохранены."
                }
            }
        }
    }

    @ViewBuilder private var syncSection: some View {
        Section("Синхронизация «\(car.name)»") {
            Picker("Автомобиль на сервере", selection: $chosen) {
                Text("Выберите автомобиль").tag(Int64?.none)
                ForEach(cars) { item in
                    Text(item.owner ? item.name : "\(item.name) · \(item.ownerDisplayName ?? "Семейный доступ")")
                        .tag(Optional(item.id))
                }
            }
            if let remoteCar {
                if remoteCar.owner && access?.pro != true {
                    Text("Для синхронизации своего автомобиля требуется Pro.")
                } else if !remoteCar.writesAllowed || access?.writable != true {
                    Text("Доступен импорт на устройство.")
                }
            }
            Toggle("Передавать локальные удаления на сервер", isOn: $syncDeletions)
            Button("Подготовить предпросмотр") { run { try await prepare() } }
                .disabled(remoteCar == nil || (remoteCar?.owner == true && access?.pro != true))
            Text("Предпросмотр охватывает все годы журнала расходов, обслуживания, чеков и ручных показаний одометра. Включите переключатель выше, чтобы также удалять с сервера удалённые локально записи.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if let preview {
            Section("Предпросмотр") {
                Text("На сервер: \(preview.plan.uploads.filter { !skippedUploads.contains($0.id) }.count) · На устройство: \(preview.plan.downloads.count) · Обновления: \(preview.plan.updates.count) · Удаления: \(preview.plan.deletions.count) · Чеки: \(preview.plan.attachmentUploads.count)")
                ForEach(preview.plan.uploads) { upload in
                    Toggle(isOn: Binding(
                        get: { !skippedUploads.contains(upload.id) },
                        set: { if $0 { skippedUploads.remove(upload.id) } else { skippedUploads.insert(upload.id) } }
                    )) { Label(upload.record.description, systemImage: "arrow.up") }
                }
                ForEach(preview.plan.downloads, id: \.key) { download in
                    Label(download.record.description, systemImage: "arrow.down")
                    if download.attachments > 0 { Text("Файлы на сервере: \(download.attachments)").font(.caption) }
                }
                ForEach(preview.plan.updates) { update in
                    Label(update.remote.record.description, systemImage: "arrow.triangle.2.circlepath")
                }
                ForEach(preview.plan.deletions) { del in
                    Label("Удалить на сервере: \(del.remote.record.description)", systemImage: "trash")
                        .foregroundStyle(.red)
                }
                ForEach(preview.plan.attachmentUploads) { att in
                    Label("Загрузить чек: \(att.remote.record.description)", systemImage: "paperclip")
                }
                ForEach(Array(preview.plan.notices.enumerated()), id: \.offset) { _, notice in
                    Label(notice, systemImage: "exclamationmark.circle")
                }
                Button("Применить изменения") { pending = .sync }
                    .disabled(preview.plan.downloads.isEmpty && preview.plan.updates.isEmpty &&
                              preview.plan.deletions.isEmpty && preview.plan.attachmentUploads.isEmpty &&
                              preview.plan.uploads.allSatisfy { skippedUploads.contains($0.id) })
            }
        }
    }

    private var familySection: some View {
        Section("Семейный доступ") {
            if access?.writable == true {
                TextField("Код или ссылка приглашения", text: $code)
                Button("Принять приглашение") { pending = .redeem }
                    .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let remoteCar, remoteCar.owner {
                Button("Показать участников и приглашения") { run { try await loadFamily() } }
                if let family {
                    Text("Свободно мест: \(family.remaining)")
                    ForEach(family.members.filter { $0.carId == remoteCar.id }) { member in
                        HStack {
                            Text(member.displayName)
                            Spacer()
                            Button("Отозвать", role: .destructive) { pending = .revokeMember(member.userId) }
                                .buttonStyle(.borderless)
                        }
                    }
                    ForEach(family.invites.filter { $0.carId == remoteCar.id && $0.redeemedAt == nil && $0.revokedAt == nil }) { invite in
                        HStack {
                            Text("Приглашение №\(invite.id)")
                            Spacer()
                            Button("Отозвать", role: .destructive) { pending = .revokeInvite(invite.id) }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                if remoteCar.writesAllowed, access?.writable == true, access?.pro == true {
                    Button(issueKeys[remoteCar.id] == nil ? "Создать приглашение" : "Повторить выдачу ссылки") { pending = .issue }
                }
                if let issued { ShareLink(item: issued) { Label("Поделиться приглашением", systemImage: "square.and.arrow.up") } }
            } else if remoteCar != nil {
                Text("Редактор может добавлять записи и менять только свои записи на сервере.")
            }
        }
    }

    @ViewBuilder private var sharingAndCalendarSection: some View {
        if let remoteCar, remoteCar.owner {
            Section("Публичные ссылки на историю") {
                Toggle("Показывать суммы в досье покупателя", isOn: $shareIncludeCosts)
                Button("Создать / обновить ссылку досье") {
                    run {
                        guard let api else { return }
                        dossierURL = try await api.shareDossier(car: remoteCar.id, includeCosts: shareIncludeCosts)
                        message = "Ссылка досье готова."
                    }
                }
                if let dossierURL {
                    ShareLink(item: dossierURL) { Label("Поделиться досье", systemImage: "doc.text.magnifyingglass") }
                }
                Button("Отозвать ссылку досье", role: .destructive) {
                    run {
                        guard let api else { return }
                        try await api.revokeDossier(car: remoteCar.id)
                        dossierURL = nil
                        message = "Ссылка досье отозвана."
                    }
                }
                Button("Создать ссылку для СТО") {
                    run {
                        guard let api else { return }
                        let res = try await api.createWorkshopLink(car: remoteCar.id)
                        workshopURL = res.url
                        workshopExpires = res.expiresAt
                        message = "Ссылка для СТО создана."
                    }
                }
                if let workshopURL {
                    ShareLink(item: workshopURL) { Label("Поделиться ссылкой для СТО", systemImage: "wrench.and.screwdriver") }
                    if let workshopExpires {
                        Text("Действует до: \(workshopExpires)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button("Отозвать ссылку для СТО", role: .destructive) {
                    run {
                        guard let api else { return }
                        try await api.revokeWorkshopLink(car: remoteCar.id)
                        workshopURL = nil
                        workshopExpires = nil
                        message = "Ссылка для СТО отозвана."
                    }
                }
            }
        }
        Section("Личный календарь напоминаний (iCal)") {
            Button("Проверить статус iCal-подписки") {
                run {
                    guard let api else { return }
                    calendarState = try await api.calendarFeedState()
                }
            }
            if let state = calendarState {
                LabeledContent("Статус", value: state.active ? "Активна" : "Не настроена")
            }
            if let calendarURL {
                ShareLink(item: calendarURL) { Label("Скопировать / открыть iCal URL", systemImage: "calendar") }
                Text(calendarURL.absoluteString).font(.caption).textSelection(.enabled)
            }
            Button(calendarState?.active == true ? "Перевыпустить iCal-ссылку…" : "Создать iCal-подписку") {
                if calendarState?.active == true {
                    confirmingCalendarRotate = true
                } else {
                    run {
                        guard let api else { return }
                        calendarURL = try await api.createOrRotateCalendarFeed()
                        calendarState = try await api.calendarFeedState()
                    }
                }
            }
            .confirmationDialog("Перевыпустить ссылку календаря?", isPresented: $confirmingCalendarRotate, titleVisibility: .visible) {
                Button("Перевыпустить", role: .destructive) {
                    run {
                        guard let api else { return }
                        calendarURL = try await api.createOrRotateCalendarFeed()
                        calendarState = try await api.calendarFeedState()
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Старый URL подписки перестанет работать. Скопируйте новый адрес в ваш календарь.")
            }
            if calendarState?.active == true || calendarURL != nil {
                Button("Отозвать iCal-подписку", role: .destructive) {
                    run {
                        guard let api else { return }
                        try await api.revokeCalendarFeed()
                        calendarURL = nil
                        calendarState = try await api.calendarFeedState()
                    }
                }
            }
        }
    }

    private func startLogin(_ provider: ProLogin.Provider) {
        do {
            let origin = try ProAPI.validatedOrigin(customServerText)
            message = ""
            login = ProLogin(provider: provider, origin: origin)
        } catch {
            message = error.localizedDescription
        }
    }

    private func clearAccount() {
        login = nil; api = nil; user = nil; access = nil
        cars = []; chosen = nil; preview = nil; family = nil
        dossierURL = nil; workshopURL = nil; workshopExpires = nil
        calendarState = nil; calendarURL = nil
        issued = nil; issueKeys = [:]; code = ""; skippedUploads = []
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy, offlineReady, garage.proTask == nil else { return }
        busy = true
        message = ""
        garage.proTask = Task { @MainActor in
            defer { busy = false; garage.proTask = nil }
            do { try await operation() }
            catch {
                if let failure = error as? ProAPI.Failure, failure.status == 401, login == nil { clearAccount() }
                message = error.localizedDescription
            }
        }
    }

    private func restoreSession() {
        guard api == nil, login == nil else { return }
        run {
            restoreFailed = false
            do {
                let origin = try ProAPI.validatedOrigin(customServerText)
                guard let restored = try await ProSessions.shared.restore(origin: origin),
                      let user = restored.session.user else { return }
                try await updateAccount(restored.api, session: restored.session, expected: user.id)
            } catch {
                restoreFailed = true
                throw error
            }
        }
    }

    private func completeLogin(_ login: ProLogin) async throws {
        let next = try await login.api()
        let (account, remembered) = try await next.signIn()
        guard let loggedIn = account.user else { throw GarageError("Вход не завершён.") }
        if user?.id != loggedIn.id || api?.serverOrigin != next.serverOrigin { clearAccount() }
        try await updateAccount(next, session: account, expected: loggedIn.id)
        restoreFailed = false
        self.login = nil
        if !remembered { message = "Вход выполнен. Сохранить сеанс на этом устройстве не удалось." }
    }

    private func updateAccount(_ api: ProAPI, session: ProAPI.Session, expected: Int64) async throws {
        guard session.user?.id == expected else {
            await api.forget()
            clearAccount()
            throw GarageError("Аккаунт изменился. Войдите заново.")
        }
        let available = try await api.cars().filter(\.active)
        try Task.checkCancellation()
        let bound = garage.data.proJournals?.first(where: { $0.scope.localCar == car.id })?.scope
        guard offlineReady else { throw GarageError("Локальный гараж недоступен.") }
        self.api = api
        user = session.user
        access = session.access
        cars = available
        if let bound, available.contains(where: { $0.id == bound.remoteCar }),
           expected == bound.account, bound.effectiveOrigin == api.serverOrigin.absoluteString {
            chosen = bound.remoteCar
        } else if !available.contains(where: { $0.id == chosen }) {
            chosen = nil
        }
        preview = nil; family = nil; issued = nil
    }

    private func scope(_ car: ProAPI.RemoteCar, account: Int64, origin: URL) -> ProScope {
        .init(localCar: self.car.id, account: account, remoteCar: car.id, origin: origin.absoluteString)
    }

    private func verify(_ api: ProAPI) async throws -> (ProAPI.User, ProAPI.Access) {
        let session = try await api.account()
        guard offlineReady else { throw GarageError("Локальный гараж недоступен.") }
        guard let actor = session.user, actor.id == user?.id else {
            await api.forget()
            clearAccount()
            throw GarageError("Сеанс завершён. Войдите снова.")
        }
        guard let entitlement = session.access else { throw GarageError("Доступ к аккаунту недоступен.") }
        access = entitlement
        return (actor, entitlement)
    }

    private func prepare() async throws {
        preview = nil
        guard let api, let chosen else { return }
        let (actor, entitlement) = try await verify(api)
        guard let selected = try await api.cars().first(where: { $0.id == chosen && $0.active }) else {
            throw GarageError("Автомобиль больше недоступен.")
        }
        guard entitlement.pro || !selected.owner else { throw GarageError("Для синхронизации своего автомобиля требуется Pro.") }
        let target = scope(selected, account: actor.id, origin: api.serverOrigin)
        let journal = try garage.data.journal(for: target)
        let remote = try await api.records(car: selected.id)
        guard offlineReady else { throw GarageError("Локальный гараж недоступен.") }
        let entries = garage.data.entries.filter { $0.carID == target.localCar }
        let plan = journal.plan(entries: entries, remote: remote,
                                writable: selected.writesAllowed && entitlement.writable,
                                includeDeletions: syncDeletions)
        preview = .init(scope: target, entries: entries, remote: remote, plan: plan)
    }

    private func apply() async throws {
        guard !Self.applying, let approved = preview, let api else { return }
        Self.applying = true
        defer { Self.applying = false }
        let omitted = skippedUploads
        let store = garage.store
        try await prepare()
        guard let current = preview, current.scope == approved.scope, current.entries == approved.entries,
              current.plan == approved.plan, current.remote == approved.remote, garage.store === store else {
            throw GarageError("Данные изменились. Проверьте новый предпросмотр.")
        }
        preview = nil
        var journal = try garage.data.journal(for: current.scope)
        let uploads = current.plan.uploads.filter { !omitted.contains($0.id) }
        try Task.checkCancellation()
        if !uploads.isEmpty {
            for item in uploads { journal.stage(item) }
            var staged = garage.data
            try staged.bind(journal)
            try garage.replaceBindings(staged.proJournals)
        }
        let generation = garage.generation
        var uploaded = 0
        do {
            for item in uploads {
                try Task.checkCancellation()
                guard offlineReady, garage.store === store, garage.generation == generation else {
                    throw GarageError("Локальный гараж изменился. Подготовьте новый предпросмотр.")
                }
                let remote = try await api.create(car: current.scope.remoteCar, upload: item, ledgerCurrency: car.effectiveCurrency)
                journal.finish(item, remote: remote)
                uploaded += 1
            }
            var deletedRemote = 0
            for del in current.plan.deletions {
                try Task.checkCancellation()
                guard offlineReady, garage.store === store, garage.generation == generation else {
                    throw GarageError("Локальный гараж изменился. Подготовьте новый предпросмотр.")
                }
                try await api.deleteRecord(car: current.scope.remoteCar, route: del.remote.record.route, id: del.remote.id)
                journal.finishDeletion(del)
                deletedRemote += 1
            }
            var uploadedReceipts = 0
            for att in current.plan.attachmentUploads {
                try Task.checkCancellation()
                guard offlineReady, garage.store === store, garage.generation == generation else {
                    throw GarageError("Локальный гараж изменился. Подготовьте новый предпросмотр.")
                }
                if let receipt = garage.data.entries.first(where: { $0.id == att.localID })?.receipt {
                    try await api.uploadAttachment(car: current.scope.remoteCar, route: att.remote.record.route,
                                                   id: att.remote.id, localID: att.localID, data: receipt)
                    uploadedReceipts += 1
                }
            }
            guard offlineReady, garage.store === store, garage.generation == generation else {
                throw GarageError("Локальный гараж изменился. Подготовьте новый предпросмотр.")
            }
            try Task.checkCancellation()
            let imports = current.plan.downloads.map { journal.stageDownload($0) }
            let updates = current.plan.updates + imports
            if !updates.isEmpty {
                var snapshot = garage.data
                for update in updates { try journal.apply(update, to: &snapshot) }
                try snapshot.bind(journal)
                try garage.save(snapshot)
            } else if uploaded > 0 || deletedRemote > 0 {
                var snapshot = garage.data
                try snapshot.bind(journal)
                try garage.replaceBindings(snapshot.proJournals)
            }
            message = "На сервер: \(uploaded) · Удалено: \(deletedRemote) · Чеков: \(uploadedReceipts) · На устройстве: \(updates.count)."
        } catch {
            throw GarageError("Подтверждено на сервере: \(uploaded). \(error.localizedDescription) Повторите с новым предпросмотром.")
        }
    }

    private func loadFamily() async throws {
        guard let api, remoteCar?.owner == true else { return }
        _ = try await verify(api)
        family = try await api.family()
    }

    private func perform(_ action: Action) async throws {
        if case .sync = action { try await apply(); return }
        guard let api else { return }
        let (actor, entitlement) = try await verify(api)
        if case .addCar = action {
            guard entitlement.pro, entitlement.writable, offlineReady,
                  (garage.data.proJournals ?? []).allSatisfy({ $0.scope.localCar != car.id }) else {
                throw GarageError("Проверьте доступ Pro и текущую привязку автомобиля.")
            }
            let currentCars = try await api.cars()
            if currentCars.contains(where: { $0.active && $0.owner && $0.name == car.name }) {
                try await updateAccount(api, session: api.account(), expected: actor.id)
                throw GarageError("Такая машина уже есть. Выберите её в списке.")
            }
            let created = try await api.addCar(name: car.name)
            try await updateAccount(api, session: api.account(), expected: actor.id)
            chosen = created.id
            return
        }
        if case .redeem = action {
            guard entitlement.writable else { throw GarageError("Аккаунт доступен только для чтения.") }
            try await api.redeem(code.trimmingCharacters(in: .whitespacesAndNewlines))
            code = ""
            try await updateAccount(api, session: api.account(), expected: actor.id)
            message = "Приглашение принято."
            return
        }
        guard let chosen, let selected = try await api.cars().first(where: { $0.id == chosen && $0.active && $0.owner }),
              offlineReady else {
            throw GarageError("Управлять доступом может владелец автомобиля.")
        }
        switch action {
        case .issue:
            guard selected.writesAllowed, entitlement.writable, entitlement.pro else { throw GarageError("Доступен только просмотр.") }
            let key = issueKeys[chosen] ?? UUID()
            issueKeys[chosen] = key
            issued = try await api.issueInvite(car: chosen, key: key)
            issueKeys[chosen] = nil
        case .revokeInvite(let id):
            guard family?.invites.contains(where: { $0.id == id && $0.carId == chosen }) == true else { return }
            try await api.revokeInvite(id)
            issued = nil
        case .revokeMember(let id):
            try await api.revokeMember(car: chosen, user: id)
        case .sync, .redeem, .addCar: return
        }
        family = try await api.family()
    }

    private func destructive(_ action: Action) -> Bool {
        switch action {
        case .revokeInvite, .revokeMember: true
        default: false
        }
    }

    private func actionTitle(_ action: Action) -> String {
        switch action {
        case .addCar: "Создать автомобиль на сервере"
        case .sync: "Синхронизировать"
        case .issue: "Создать ссылку"
        case .revokeInvite: "Отозвать приглашение"
        case .revokeMember: "Отозвать доступ"
        case .redeem: "Принять приглашение"
        }
    }
}
#endif
