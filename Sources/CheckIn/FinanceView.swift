import Charts
import GarageCore
import SwiftUI

struct FinanceView: View {
    let car: Car
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @AppStorage private var storedPlan: Data
    @State private var range = Period.quarter
    @State private var start = Calendar.current.date(byAdding: .month, value: -2, to: .now) ?? .now
    @State private var end = Date.now
    @State private var selectedDate: Date?

    init(car: Car) {
        self.car = car
        _storedPlan = AppStorage(wrappedValue: Data(), FinancePlan.key(car.id))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let current = garage.data.cars.first(where: { $0.id == car.id }) {
                    let finance = Finance(car: current, entries: garage.data.entries)
                    let period = dateRange(finance)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            chart(finance, period: period)
                            signals(finance)
                            budgets(finance)
                            reserve(finance)
                            unplanned(finance.expenses(in: period))
                            replacement(finance)
                        }
                        .frame(maxWidth: 680)
                        .padding()
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    ContentUnavailableView("Автомобиль недоступен", systemImage: "car")
                }
            }
            .navigationTitle("Финансы")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 650, minHeight: 560)
        #endif
    }

    private var plan: FinancePlan { FinancePlan.decode(storedPlan) }

    private func setting<Value>(_ path: WritableKeyPath<FinancePlan, Value>) -> Binding<Value> {
        Binding {
            plan[keyPath: path]
        } set: { newValue in
            var updated = plan
            updated[keyPath: path] = newValue
            if let data = try? JSONEncoder().encode(updated) { storedPlan = data }
        }
    }

    private func chart(_ finance: Finance, period: DateInterval) -> some View {
        let months = finance.months(in: period)
        let calendar = Calendar.current
        let selectedMonth = selectedDate.flatMap { date in
            months.first { calendar.isDate($0.id, equalTo: date, toGranularity: .month) }
        }
        return financePanel("Расходы", icon: "chart.bar.xaxis") {
            Picker("Период", selection: $range) {
                ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            if range == .custom {
                DatePicker("Начало", selection: $start, in: ...end, displayedComponents: .date)
                DatePicker("Конец", selection: $end, in: start...max(start, .now), displayedComponents: .date)
            }
            LabeledContent("За выбранный период", value: FinanceIntent.money(Finance.total(finance.expenses(in: period))))
                .font(.headline)
            if months.isEmpty {
                financeCaption("В журнале нет расходов за этот период.")
            } else {
                Chart(months) { month in
                    BarMark(x: .value("Месяц", month.id, unit: .month),
                            y: .value("Расходы, ₽", NSDecimalNumber(decimal: month.rubles).doubleValue))
                        .foregroundStyle(selectedMonth == nil || selectedMonth?.id == month.id
                                         ? Color.accentColor : Color.accentColor.opacity(0.35))
                        .accessibilityLabel(FinanceIntent.month(month.id))
                        .accessibilityValue(FinanceIntent.money(month.rubles))
                }
                .chartXSelection(value: $selectedDate)
                .frame(height: 190)
                if let selectedMonth {
                    LabeledContent(FinanceIntent.month(selectedMonth.id), value: FinanceIntent.money(selectedMonth.rubles))
                }
            }
        }
        .onChange(of: period) { selectedDate = nil }
    }

    private func signals(_ finance: Finance) -> some View {
        financePanel("Изменения по журналу", icon: "waveform.path") {
            if let change = finance.change {
                LabeledContent(FinanceIntent.month(change.previous.start), value: FinanceIntent.money(change.previousRubles))
                LabeledContent(FinanceIntent.month(change.recent.start), value: FinanceIntent.money(change.recentRubles))
                LabeledContent("Разница", value: FinanceIntent.money(change.difference))
                ForEach([Kind.fuel, .service, .expense], id: \.self) { kind in
                    if let amount = change.byKind[kind], amount != 0 {
                        LabeledContent(kind.label, value: FinanceIntent.money(amount))
                            .font(.subheadline)
                    }
                }
            } else {
                financeCaption("Для сравнения нужны расходы за два последних завершённых месяца.")
            }
            if let anomaly = finance.insights.latestFuelAnomaly {
                Divider()
                let locale = Locale(identifier: "ru_RU")
                let consumption = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1)).locale(locale)
                let change = anomaly.change.formatted(.percent.precision(.fractionLength(0)).locale(locale))
                Text("Расход топлива изменился на \(change)")
                    .font(.subheadline.weight(.semibold))
                financeCaption("\(FinanceIntent.date(anomaly.interval.start)) – \(FinanceIntent.date(anomaly.interval.end)), \(anomaly.interval.distance) км между полными баками. \(anomaly.interval.consumption.formatted(consumption)) л/100 км при обычных \(anomaly.baseline.formatted(consumption)) л/100 км.")
            }
        }
    }

    private func budgets(_ finance: Finance) -> some View {
        financePanel("Бюджет и накопления", icon: "target") {
            moneyField("Бюджет на месяц, ₽", setting(\.budget))
            LabeledContent("Расходы в этом месяце", value: FinanceIntent.money(finance.currentMonthRubles))
            if let budget = FinancePlan.amount(plan.budget), budget > 0 {
                let remaining = budget - finance.currentMonthRubles
                LabeledContent(remaining < 0 ? "Превышение бюджета" : "Осталось до лимита",
                               value: FinanceIntent.money(abs(remaining)))
                    .foregroundStyle(remaining < 0 ? Color.orange : Color.primary)
            }
            Divider()
            TextField("Название цели", text: setting(\.goalName))
            moneyField("Сумма цели, ₽", setting(\.goal))
            moneyField("Уже накоплено, ₽", setting(\.saved))
            if let goal = FinancePlan.amount(plan.goal), goal > 0,
               let saved = FinancePlan.amount(plan.saved.isEmpty ? "0" : plan.saved) {
                ProgressView(value: NSDecimalNumber(decimal: min(1, saved / goal)).doubleValue) {
                    Text("Накоплено \(FinanceIntent.money(saved)) из \(FinanceIntent.money(goal))")
                }
                LabeledContent("Осталось накопить", value: FinanceIntent.money(max(0, goal - saved)))
            }
            Divider()
            Toggle("Указать дату покупки", isOn: Binding(
                get: { plan.purchaseDay != nil },
                set: { setting(\.purchaseDay).wrappedValue = $0 ? MaintenanceDay(.now) : nil }
            ))
            if plan.purchaseDay != nil {
                DatePicker("Дата покупки", selection: Binding(
                    get: { plan.purchaseDay?.date() ?? .now },
                    set: { setting(\.purchaseDay).wrappedValue = MaintenanceDay($0) }
                ), in: ...Date.now, displayedComponents: .date)
            }
        }
    }

    private func reserve(_ finance: Finance) -> some View {
        financePanel("Резерв на обслуживание", icon: "calendar.badge.clock") {
            if finance.reserves.isEmpty {
                financeCaption("Нет работ с датой до \(FinanceIntent.date(finance.reserveThrough)).")
            } else {
                let unpriced = finance.reserves.count { $0.rubles == nil }
                LabeledContent("Известная сумма до \(FinanceIntent.date(finance.reserveThrough))",
                               value: unpriced == finance.reserves.count ? "Без оценки" :
                                FinanceIntent.money(finance.knownReserveRubles))
                ForEach(finance.reserves) { item in
                    reserveRow(item)
                }
            }
            if !finance.undatedReserves.isEmpty {
                DisclosureGroup("Работы без прогноза даты") {
                    ForEach(finance.undatedReserves) { reserveRow($0) }
                }
            }
        }
    }

    private func reserveRow(_ item: Finance.Reserve) -> some View {
        LabeledContent {
            Text(item.rubles.map(FinanceIntent.money) ?? "Без оценки")
        } label: {
            Text(item.category.isEmpty ? "Обслуживание" : item.category)
            if let date = item.dueDate {
                let label = item.isOverdue ? "Просрочено · " : item.isMileageForecast ? "По пробегу · " : ""
                Text(label + FinanceIntent.date(date))
            }
        }
    }

    private func unplanned(_ rows: [Entry]) -> some View {
        let candidates = rows.filter { $0.kopecks > 0 }.reversed()
        let ids = plan.unplanned
        let marked = candidates.filter { ids.contains($0.id) }
        return financePanel("Внеплановые расходы", icon: "exclamationmark.circle") {
            LabeledContent("Отмечено за период", value: FinanceIntent.money(Finance.total(marked)))
            if !candidates.isEmpty {
                DisclosureGroup("Отметить расходы") {
                    ForEach(Array(candidates)) { entry in
                        Toggle(isOn: Binding(
                            get: { plan.unplanned.contains(entry.id) },
                            set: { enabled in
                                var ids = plan.unplanned
                                if enabled { ids.insert(entry.id) } else { ids.remove(entry.id) }
                                setting(\.unplanned).wrappedValue = ids
                            }
                        )) {
                            VStack(alignment: .leading) {
                                Text(entry.category.isEmpty ? entry.kind.label : entry.category)
                                financeCaption("\(FinanceIntent.date(entry.date)) · \(FinanceIntent.money(Decimal(entry.kopecks) / 100))")
                            }
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
        }
    }

    private func replacement(_ finance: Finance) -> some View {
        financePanel("Сценарий замены автомобиля", icon: "arrow.left.arrow.right") {
            moneyField("Цена покупки, ₽", setting(\.replacementPrice))
            moneyField("Выручка от продажи, ₽", setting(\.sale))
            moneyField("Расходы нового авто в месяц, ₽", setting(\.replacementMonthly))
            if let forecast = finance.insights.forecast {
                let current = Decimal(forecast.expectedRubles)
                LabeledContent("Текущие расходы в месяц", value: FinanceIntent.money(current))
                financeCaption("Среднее по трём последним завершённым месяцам.")
                if let price = FinancePlan.amount(plan.replacementPrice), price > 0,
                   let sale = FinancePlan.amount(plan.sale),
                   let monthly = FinancePlan.amount(plan.replacementMonthly) {
                    let scenario = Finance.Replacement(price: price, sale: sale, currentMonthly: current,
                                                       replacementMonthly: monthly)
                    LabeledContent("Доплата при замене", value: FinanceIntent.money(scenario.upfront))
                    LabeledContent("Разница расходов за первый год", value: FinanceIntent.money(scenario.differenceAfterYear))
                    if let months = scenario.paybackMonths {
                        LabeledContent("Окупаемость", value: months.formatted(.number.precision(.fractionLength(1))) + " мес.")
                    }
                    financeCaption("Положительная разница означает, что замена дороже. В расчёте цена покупки, выручка от продажи и ежемесячные расходы.")
                }
            } else {
                financeCaption("Для сценария нужны расходы за три последних завершённых месяца с неотрицательными итогами.")
            }
        }
    }

    private func moneyField(_ label: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(label, text: value)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            if !value.wrappedValue.isEmpty && FinancePlan.amount(value.wrappedValue) == nil {
                financeCaption("Введите сумму в рублях, до двух знаков после запятой.")
            }
        }
    }

    private enum Period: String, CaseIterable {
        case month = "Текущий месяц"
        case quarter = "3 месяца"
        case year = "12 месяцев"
        case all = "Всё время"
        case custom = "Выбрать даты"
    }

    private func dateRange(_ finance: Finance) -> DateInterval {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let month = finance.currentMonth.start
        let lower: Date
        switch range {
        case .month: lower = month
        case .quarter: lower = calendar.date(byAdding: .month, value: -2, to: month) ?? month
        case .year: lower = calendar.date(byAdding: .month, value: -11, to: month) ?? month
        case .all: lower = finance.firstRecordDate ?? today
        case .custom: lower = start
        }
        let upper = calendar.startOfDay(for: range == .custom ? end : today)
        return DateInterval(start: calendar.startOfDay(for: lower),
                            end: calendar.date(byAdding: .day, value: 1, to: upper) ?? upper)
    }
}

struct FinancePlan: Codable {
    var budget = ""
    var goalName = ""
    var goal = ""
    var saved = ""
    var replacementPrice = ""
    var sale = ""
    var replacementMonthly = ""
    var purchaseDay: MaintenanceDay?
    var unplanned = Set<UUID>()

    static func key(_ carID: UUID) -> String { "finance.plan." + carID.uuidString }

    static func decode(_ data: Data) -> Self {
        (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    static func amount(_ input: String) -> Decimal? {
        let text = input.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let whole = parts.first, !whole.isEmpty,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              parts.count == 1 || (1...2).contains(parts[1].count),
              let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
              value <= 90_000_000_000 else { return nil }
        return value
    }
}

func financePanel<Content: View>(
    _ title: String, icon: String, @ViewBuilder content: () -> Content
) -> some View {
    VStack(alignment: .leading, spacing: 12) {
        Label(title, systemImage: icon).font(.headline).accessibilityAddTraits(.isHeader)
        content()
    }
    .monospacedDigit()
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
}

func financeCaption(_ title: String) -> some View {
    Text(title).font(.footnote).foregroundStyle(.secondary)
}
