import GarageCore
import SwiftUI

// MARK: - Parking Tracker

struct ParkingToolView: View {
    let car: Car
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss

    @State private var session: ParkingSession?
    @State private var city: ParkingCity = .moscow
    @State private var zone = ""
    @State private var plate = ""
    @State private var spotNote = ""
    @State private var hours = 2
    @State private var hourlyRate = "380"
    @State private var finalCost = ""
    @State private var status = ""

    private var storageKey: String { "parking.session.\(car.id.uuidString)" }

    var body: some View {
        NavigationStack {
            Form {
                if let active = session {
                    Section("Активная парковка") {
                        LabeledContent("Начало", value: active.startedAt.formatted(date: .omitted, time: .shortened))
                        LabeledContent("Окончание", value: active.endsAt.formatted(date: .omitted, time: .shortened))
                        if !active.spotNote.isEmpty { LabeledContent("Место", value: active.spotNote) }
                        if !active.zone.isEmpty { LabeledContent("Зона", value: active.zone) }
                        let est = active.estimatedCostMinor()
                        if est > 0 {
                            LabeledContent("Оценка стоимости", value: car.effectiveCurrency.format(minor: est))
                        }
                    }
                    if let number = active.city.smsNumber {
                        Section("Оплата по SMS (\(number))") {
                            if let pay = active.city.paySMS(zone: active.zone, plate: active.plate, hours: max(1, active.plannedMinutes / 60)) {
                                LabeledContent("Оплатить") { Text(pay).font(.monospaced(.body)()).textSelection(.enabled) }
                            }
                            if let ext = active.city.extendSMS(hours: 1) {
                                LabeledContent("Продлить на 1 ч") { Text(ext).font(.monospaced(.body)()).textSelection(.enabled) }
                            }
                            if let stop = active.city.stopSMS {
                                LabeledContent("Остановить") { Text(stop).font(.monospaced(.body)()).textSelection(.enabled) }
                            }
                        }
                    }
                    Section("Завершить парковку") {
                        TextField("Фактическая сумма (\(car.effectiveCurrency.symbol))", text: $finalCost)
                        Button("Я уехал и записать расход") { finishParking(active, logExpense: true) }
                            .buttonStyle(.borderedProminent)
                        Button("Я уехал без записи расхода", role: .destructive) { finishParking(active, logExpense: false) }
                    }
                } else {
                    Section("Я припарковался") {
                        Picker("Город", selection: $city) {
                            ForEach(ParkingCity.allCases) { Text($0.label).tag($0) }
                        }
                        TextField("Номер зоны (например, 1004)", text: $zone)
                        TextField("Госномер (например, А123АА777)", text: $plate)
                        TextField("Этаж, место, ориентир", text: $spotNote)
                        Stepper("Длительность: \(hours) ч", value: $hours, in: 1...24)
                        TextField("Тариф в час (\(car.effectiveCurrency.symbol))", text: $hourlyRate)
                        Button("Сохранить парковку") { startParking() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
            }
            .formStyle(.grouped)
            .navigationTitle("Парковка")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
            .onAppear(perform: loadSession)
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 560, minHeight: 440)
        #endif
    }

    private func loadSession() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(ParkingSession.self, from: data) {
            session = decoded
            let est = decoded.estimatedCostMinor()
            if est > 0 { finalCost = String(format: "%.2f", Double(est) / 100.0) }
        }
    }

    private func startParking() {
        let rateMinor = scaled(hourlyRate, digits: 2) ?? 0
        let next = ParkingSession(carID: car.id, startedAt: .now, city: city, zone: zone, plate: plate,
                                  spotNote: spotNote, plannedMinutes: hours * 60, hourlyRateMinor: rateMinor)
        if let encoded = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(encoded, forKey: storageKey)
        }
        session = next
        status = "Парковка сохранена."
    }

    private func finishParking(_ active: ParkingSession, logExpense: Bool) {
        if logExpense {
            let amount = scaled(finalCost, digits: 2) ?? active.estimatedCostMinor()
            if amount > 0 {
                do {
                    var data = garage.data
                    data.entries.append(active.makeExpenseEntry(amountMinor: amount))
                    try garage.save(data)
                    status = "Расход на парковку записан."
                } catch {
                    status = error.localizedDescription
                    return
                }
            }
        }
        UserDefaults.standard.removeObject(forKey: storageKey)
        session = nil
    }
}

// MARK: - Trip Split Calculator

struct TripSplitView: View {
    let car: Car
    @Environment(\.dismiss) private var dismiss

    @State private var participantsText = "Глеб, Анна, Иван"
    @State private var title = ""
    @State private var paidBy = ""
    @State private var amountText = ""
    @State private var items: [TripSplit.ExpenseItem] = []

    private var participants: [String] {
        participantsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var split: TripSplit { TripSplit(items: items) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Участники (через запятую)") {
                    TextField("Имена", text: $participantsText)
                }
                Section("Добавить трату") {
                    TextField("Что оплатили (бензин, М11, отель)", text: $title)
                    Picker("Кто оплатил", selection: $paidBy) {
                        ForEach(participants, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Сумма (\(car.effectiveCurrency.symbol))", text: $amountText)
                    Button("Добавить в расчёт") { addItem() }
                        .disabled(participants.isEmpty || amountText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !items.isEmpty {
                    Section("Траты (всего \(car.effectiveCurrency.format(minor: split.totalMinor)))") {
                        ForEach(items) { item in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(item.title)
                                    Text("Оплатил: \(item.paidBy)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(car.effectiveCurrency.format(minor: item.amountMinor))
                            }
                        }
                        .onDelete { items.remove(atOffsets: $0) }
                    }
                    Section("Переводы для расчёта") {
                        if split.transfers.isEmpty {
                            Text("Все расчёты сбалансированы.")
                        } else {
                            ForEach(split.transfers) { t in
                                LabeledContent("\(t.from) → \(t.to)", value: car.effectiveCurrency.format(minor: t.amountMinor))
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Разделить поездку")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
            .onAppear { if paidBy.isEmpty { paidBy = participants.first ?? "" } }
            .onChange(of: participantsText) { if !participants.contains(paidBy) { paidBy = participants.first ?? "" } }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 560, minHeight: 460)
        #endif
    }

    private func addItem() {
        guard let minor = scaled(amountText, digits: 2), minor > 0 else { return }
        let payer = paidBy.isEmpty ? (participants.first ?? "") : paidBy
        guard !payer.isEmpty else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        items.append(.init(title: name.isEmpty ? "Расход" : name, paidBy: payer, amountMinor: minor, participants: participants))
        title = ""
        amountText = ""
    }
}

// MARK: - Calculators, Health Score, Oil Hours, Tax, Repair vs Sell, VIN & STS

struct CalculatorsAndVINView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case health = "Здоровье и масло"
        case tax = "Налог и ремонт"
        case vin = "VIN и СТС"
        var id: String { rawValue }
    }

    let car: Car
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Tab = .health
    @State private var kmSinceOil = "6500"
    @State private var avgSpeed = 32.0

    @State private var hp = "249"
    @State private var region: TransportTaxRegion = .moscow
    @State private var monthsOwned = 12
    @State private var luxury = false

    @State private var marketValue = "3200000"
    @State private var upcomingRepair = "250000"
    @State private var currentAnnual = "200000"
    @State private var replacementPrice = "5200000"
    @State private var replacementAnnual = "150000"

    @State private var vinInput = ""
    @State private var stsText = ""
    @State private var status = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("Раздел", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                switch tab {
                case .health: healthSection
                case .tax: taxAndRepairSection
                case .vin: vinAndSTSSection
                }

                if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
            }
            .formStyle(.grouped)
            .navigationTitle("Калькуляторы и VIN")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
            .onAppear {
                if vinInput.isEmpty { vinInput = car.passport?.specifications.vin ?? "" }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 640, minHeight: 500)
        #endif
    }

    @ViewBuilder private var healthSection: some View {
        let health = VehicleHealthScore.evaluate(car: car, entries: garage.data.entries)
        Section("Индекс здоровья автомобиля") {
            if let score = health.score {
                LabeledContent("Оценка", value: "\(score) / 100")
                if health.factors.isEmpty {
                    Text("Просроченных и срочных работ нет.").foregroundStyle(.secondary)
                } else {
                    ForEach(health.factors) { factor in
                        LabeledContent(factor.title, value: "−\(factor.deduction) (станет \(factor.scoreIfResolved))")
                    }
                }
            } else {
                Text("Добавьте сервисные записи с плановым пробегом или датой ТО, чтобы рассчитать индекс здоровья.")
                    .foregroundStyle(.secondary)
            }
        }

        let oil = OilEngineHours.estimate(kmSinceOil: Int(kmSinceOil) ?? 0, averageSpeedKMH: avgSpeed)
        Section("Моточасы масла ДВС") {
            TextField("Пробег после замены масла (км)", text: $kmSinceOil)
            HStack {
                Text("Средняя скорость: \(Int(avgSpeed)) км/ч")
                Slider(value: $avgSpeed, in: 15...90, step: 1)
            }
            LabeledContent("Оценка моточасов", value: "\(Int(oil.estimatedHours.rounded())) / \(Int(oil.recommendedLimitHours)) ч")
            ProgressView(value: min(1.0, oil.progress))
                .tint(oil.overdue ? .red : .accentColor)
            if oil.overdue {
                Text("Рекомендуется запланировать замену масла.").foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private var taxAndRepairSection: some View {
        let tax = TransportTaxResult.calculate(horsepower: Int(hp) ?? 0, region: region,
                                               monthsOwned: monthsOwned, luxuryMultiplier: luxury ? 3.0 : 1.0)
        Section("Транспортный налог (РФ)") {
            Picker("Регион", selection: $region) {
                ForEach(TransportTaxRegion.allCases) { Text($0.label).tag($0) }
            }
            TextField("Мощность (л.с.)", text: $hp)
            Stepper("Месяцев владения: \(monthsOwned)", value: $monthsOwned, in: 1...12)
            Toggle("Налог на роскошь (×3)", isOn: $luxury)
            LabeledContent("Ставка", value: "\(tax.ratePerHP) ₽/л.с.")
            LabeledContent("Налог за год", value: "\(tax.annualRubles.formatted()) ₽")
            if monthsOwned < 12 {
                LabeledContent("За \(monthsOwned) мес.", value: "\(tax.proratedRubles.formatted()) ₽")
            }
        }

        let rvs = RepairVsSell.compare(
            currentMarketValue: Int64(marketValue) ?? 0,
            upcomingRepairCost: Int64(upcomingRepair) ?? 0,
            currentAnnualUpkeep: Int64(currentAnnual) ?? 0,
            replacementPrice: Int64(replacementPrice) ?? 0,
            replacementAnnualUpkeep: Int64(replacementAnnual) ?? 0
        )
        Section("Ремонтировать или продать (горизонт 2 года)") {
            TextField("Рыночная цена текущей машины", text: $marketValue)
            TextField("Предстоящий ремонт", text: $upcomingRepair)
            TextField("Годовое содержание текущей", text: $currentAnnual)
            TextField("Цена замены", text: $replacementPrice)
            TextField("Годовое содержание замены", text: $replacementAnnual)
            LabeledContent("Оставить (2 года)", value: "\(rvs.keepTwoYearCost.formatted()) ₽")
            LabeledContent("Заменить (2 года)", value: "\(rvs.replaceTwoYearCost.formatted()) ₽")
            Text(rvs.favorKeeping ? "Выгоднее оставить и отремонтировать (разница \(abs(rvs.netDifference).formatted()) ₽)." :
                 "Выгоднее поменять автомобиль (разница \(abs(rvs.netDifference).formatted()) ₽).")
                .font(.subheadline.weight(.medium))
        }
    }

    @ViewBuilder private var vinAndSTSSection: some View {
        Section("Декодер VIN и справочник BMW") {
            TextField("17-значный VIN", text: $vinInput)
            if let info = VINInfo.decode(vinInput) {
                LabeledContent("Производитель", value: info.manufacturer)
                LabeledContent("Страна", value: info.country)
                if let year = info.modelYear { LabeledContent("Модельный год", value: "\(year)") }
                if let bmw = info.bmwHint {
                    LabeledContent("Кузов BMW", value: bmw.chassis)
                    LabeledContent("Поколение", value: bmw.generation)
                    LabeledContent("Двигатели", value: bmw.commonEngines)
                    Text(bmw.serviceNotes).font(.caption).foregroundStyle(.secondary)
                }
                Button("Сохранить VIN в паспорт автомобиля") { saveVINToPassport(info.vin) }
            } else if !vinInput.isEmpty {
                Text("Введите 17 символов латиницы/цифр без I, O, Q.").font(.caption).foregroundStyle(.secondary)
            }
        }

        Section("Разбор текста СТС (OCR)") {
            TextEditor(text: $stsText).frame(minHeight: 80)
            let parsed = STSParsedData.parse(ocrText: stsText)
            if let v = parsed.vin { LabeledContent("VIN", value: v) }
            if let p = parsed.plate { LabeledContent("Госномер", value: p) }
            if let y = parsed.year { LabeledContent("Год", value: "\(y)") }
            if let power = parsed.horsepower { LabeledContent("Мощность", value: "\(power) л.с.") }
            if let sts = parsed.stsNumber { LabeledContent("Номер СТС", value: sts) }
            if let color = parsed.color { LabeledContent("Цвет", value: color) }
            if let v = parsed.vin {
                Button("Перенести VIN и мощность") {
                    vinInput = v
                    if let power = parsed.horsepower { hp = "\(power)" }
                    status = "Данные СТС перенесены."
                }
            }
        }
    }

    private func saveVINToPassport(_ vin: String) {
        do {
            var data = garage.data
            guard let idx = data.cars.firstIndex(where: { $0.id == car.id }) else { return }
            var passport = data.cars[idx].passport ?? VehiclePassport()
            passport.specifications.vin = vin
            data.cars[idx].passport = passport
            try garage.save(data)
            status = "VIN сохранён в паспорте."
        } catch {
            status = error.localizedDescription
        }
    }
}
