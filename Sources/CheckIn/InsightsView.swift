import Charts
import GarageCore
import SwiftUI

struct InsightsView: View {
    let car: Car
    let entries: [Entry]
    let report: Report
    @State private var page = 0

    var body: some View {
        let data = CarInsights(car: car, entries: entries, calendar: .insights)
        VStack(alignment: .leading, spacing: 16) {
            Picker("Показатели", selection: $page) {
                Text("Сводка").tag(0)
                Text("Прогноз").tag(1)
                Text("Сравнение").tag(2)
                Text("Год").tag(3)
            }.pickerStyle(.segmented).labelsHidden()
            switch page {
            case 1:
                forecast(data.forecast)
                TripCostPanel(estimatedConsumption: data.tripConsumption, estimatedPrice: data.tripPrice)
                DepreciationPanel(carID: car.id, monthly: data.monthlyAverage)
            case 2:
                fuel(data)
                comparison("Последние два месяца", data.monthComparison,
                           empty: "Нужны записи о расходах за два последних завершённых месяца.")
                comparison("Зима к зиме", data.winterComparison,
                           empty: "Нужны записи о расходах за каждый месяц двух последних завершённых зим.")
            case 3:
                AnnualReplay(car: car, data: data)
            default:
                ownership(data.ownership, average: data.monthlyAverage)
                Insights(report: report)
            }
        }
        .environment(\.locale, .insights)
    }

    private func ownership(_ summary: CarInsights.Summary, average: Double?) -> some View {
        InsightsPanel(title: "Стоимость владения", icon: "rublesign.circle") {
            if summary.spendingCount > 0 {
                Text(rubles(Double(summary.total) / 100))
                    .font(.largeTitle.bold())
                    .monospacedDigit()
                caption("Расходы по журналу за всё время, с учётом возвратов.")
                if let average {
                    LabeledContent("В среднем за месяц с расходами", value: rubles(average))
                }
                ForEach([Kind.fuel, .service, .expense], id: \.self) { kind in
                    if let amount = summary.byKind[kind] {
                        LabeledContent(kindTitle(kind), value: rubles(Double(amount) / 100))
                    }
                }
            } else {
                caption("Добавьте расходы, чтобы увидеть стоимость владения по журналу.")
            }
            if let distance = summary.distance {
                LabeledContent("Пробег между записями", value: kilometers(distance))
            }
            if let rate = summary.rublesPerKM {
                LabeledContent("Расходы на километр", value: rubles(rate))
            }
        }
    }

    private func forecast(_ forecast: CarInsights.Forecast?) -> some View {
        InsightsPanel(title: "Прогноз на следующий месяц", icon: "calendar") {
            if let forecast {
                LabeledContent(monthLabel(forecast.month), value: rubles(forecast.expectedRubles))
                    .font(.headline)
                LabeledContent("Разброс за эти месяцы",
                               value: "\(rubles(forecast.observedRange.lowerBound)) – \(rubles(forecast.observedRange.upperBound))")
                caption("Среднее по журналу за три завершённых месяца. Разовые траты влияют на оценку.")
            } else {
                caption("Для оценки нужны расходы за каждый из трёх последних завершённых месяцев и неотрицательные итоги.")
            }
        }
    }

    private func fuel(_ data: CarInsights) -> some View {
        InsightsPanel(title: "Отклонения расхода топлива", icon: "fuelpump") {
            if let anomaly = data.latestFuelAnomaly {
                let date = anomaly.interval.end.formatted(.dateTime.day().month().year().locale(.insights))
                LabeledContent("Интервал до \(date)", value: consumption(anomaly.interval.consumption))
                LabeledContent("Обычный расход", value: consumption(anomaly.baseline))
                let difference = abs(anomaly.change).formatted(.percent.precision(.fractionLength(0)).locale(.insights))
                Text(anomaly.change > 0 ? "Выше обычного на \(difference)" : "Ниже обычного на \(difference)")
                    .font(.headline)
                caption("Проверьте заправки и условия поездки на этом отрезке.")
            } else {
                caption("Заметное отклонение появится здесь при сравнении последнего замера как минимум с тремя предыдущими.")
            }
            caption("Замер от полного бака до полного, от 100 км, с учётом промежуточных заправок.")
        }
    }

    private func comparison(_ title: String, _ data: CarInsights.Comparison?, empty: String) -> some View {
        InsightsPanel(title: title, icon: "arrow.left.arrow.right") {
            if let data {
                LabeledContent(periodLabel(data.recent), value: rubles(Double(data.recentTotal) / 100))
                LabeledContent(periodLabel(data.previous), value: rubles(Double(data.previousTotal) / 100))
                if let recent = data.recentConsumption, let previous = data.previousConsumption {
                    LabeledContent("Средний расход топлива", value: "\(consumption(previous)) → \(consumption(recent))")
                }
                caption("Расходы по записям. Расход топлива показан при наличии двух замеров от полного бака до полного в каждом периоде.")
            } else {
                caption(empty)
            }
        }
    }
}

private struct TripCostPanel: View {
    let estimatedConsumption: Double?
    let estimatedPrice: Double?
    @State private var distance = ""
    @State private var manualConsumption = ""
    @State private var manualPrice = ""

    var body: some View {
        InsightsPanel(title: "Стоимость поездки", icon: "point.topleft.down.to.point.bottomright.curvepath") {
            input("Расстояние, км", text: $distance)
            input("Расход, л/100 км", text: $manualConsumption, prompt: estimatedConsumption.map { number($0) })
            input("Цена, ₽/л", text: $manualPrice, prompt: estimatedPrice.map { number($0) })
            if (manualConsumption.isEmpty && estimatedConsumption != nil) || (manualPrice.isEmpty && estimatedPrice != nil) {
                caption("Автозаполнение по журналу за последние 90 дней. Цена взята из последней заправки с суммой и объёмом. Значения можно заменить.")
            }
            if let km = decimal(distance),
               let rate = manualConsumption.isEmpty ? estimatedConsumption : decimal(manualConsumption),
               let price = manualPrice.isEmpty ? estimatedPrice : decimal(manualPrice),
               let cost = CarInsights.tripCost(distance: km, consumption: rate, price: price) {
                LabeledContent("На топливо", value: rubles(cost)).font(.headline)
            } else {
                caption("Укажите положительные расстояние, расход и цену топлива.")
            }
        }
    }
}

private struct DepreciationPanel: View {
    @AppStorage private var value: String
    @AppStorage private var annualPercent: String

    let monthly: Double?

    init(carID: UUID, monthly: Double?) {
        self.monthly = monthly
        let key = "checkin.insights.depreciation.\(carID.uuidString)"
        _value = AppStorage(wrappedValue: "", key + ".value")
        _annualPercent = AppStorage(wrappedValue: "", key + ".annualPercent")
    }

    var body: some View {
        InsightsPanel(title: "Амортизация", icon: "chart.line.downtrend.xyaxis") {
            input("Текущая оценка автомобиля, ₽", text: $value)
            input("Падение стоимости за год, %", text: $annualPercent)
            if let current = decimal(value), let percent = decimal(annualPercent),
               let loss = CarInsights.annualDepreciation(value: current, percent: percent) {
                if let monthly {
                    LabeledContent("В месяц с учётом амортизации", value: rubles(monthly + loss / 12)).font(.headline)
                }
                LabeledContent("Потеря за год", value: rubles(loss))
                LabeledContent("Оценка через год", value: rubles(current - loss)).font(.headline)
            } else {
                caption("Укажите текущую стоимость и процент от 0 до 100.")
            }
            caption("Расчёт по вашим допущениям. Они хранятся на этом устройстве отдельно для каждого автомобиля.")
        }
    }
}

private struct AnnualReplay: View {
    let car: Car
    let data: CarInsights
    @State private var selectedYear: Int?
    @State private var selectedMonth: Date?

    var body: some View {
        InsightsPanel(title: "Итоги года", icon: "clock.arrow.circlepath") {
            if let year = selectedYear.flatMap(data.replay) ?? data.years.first.flatMap(data.replay) {
                Picker("Год", selection: Binding(
                    get: { year.year },
                    set: { selectedYear = $0; selectedMonth = nil }
                )) {
                    ForEach(data.years, id: \.self) { Text(String($0)).tag($0) }
                }
                YearCard(car: car, year: year)
                let spending = year.months.filter { $0.summary.spendingCount > 0 }
                if !spending.isEmpty {
                    Chart(spending) { month in
                        BarMark(
                            x: .value("Месяц", month.id, unit: .month),
                            y: .value("Расходы, ₽", Double(month.summary.total) / 100)
                        )
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel(monthLabel(month.id))
                        .accessibilityValue(rubles(Double(month.summary.total) / 100))
                    }
                    .frame(height: 145)
                    .accessibilityLabel("Расходы по месяцам")
                    LabeledContent("Расходы по журналу", value: rubles(Double(year.summary.total) / 100))
                }
                if let distance = year.summary.distance {
                    LabeledContent("Пробег между записями", value: kilometers(distance))
                }
                let month = year.months.first(where: { $0.id == selectedMonth }) ?? year.months.first
                if let month {
                    Picker("Месяц в журнале", selection: Binding(
                        get: { month.id },
                        set: { selectedMonth = $0 }
                    )) {
                        ForEach(year.months) { Text(monthLabel($0.id)).tag($0.id) }
                    }
                    LabeledContent("Записей за месяц", value: String(month.summary.recordCount))
                    if month.summary.spendingCount > 0 {
                        LabeledContent("Расходы за месяц", value: rubles(Double(month.summary.total) / 100))
                    }
                }
                ShareLink(item: recap(year)) {
                    Label("Поделиться итогами", systemImage: "square.and.arrow.up")
                }
            } else {
                caption("Итоги появятся после первой записи в журнале.")
            }
        }
    }

    private func recap(_ year: CarInsights.Year) -> String {
        var lines = ["\(car.name) · \(year.year)", "Записей в журнале — \(year.summary.recordCount)"]
        if year.summary.spendingCount > 0 {
            lines.append("Расходы по журналу — \(rubles(Double(year.summary.total) / 100))")
        }
        if let distance = year.summary.distance {
            lines.append("Пробег между записями — \(kilometers(distance))")
        }
        return lines.joined(separator: "\n")
    }
}

private struct InsightsPanel<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            content.monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
    }
}

private func input(_ label: String, text: Binding<String>, prompt: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        Text(label).font(.subheadline).accessibilityHidden(true)
        TextField(label, text: text, prompt: prompt.map { Text($0) })
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
    }
}

private func caption(_ text: String) -> some View {
    Text(text).font(.footnote).foregroundStyle(.secondary)
}

private extension Locale {
    static let insights = Locale(identifier: "ru_RU")
}

private extension Calendar {
    static var insights: Calendar { Calendar(identifier: .gregorian) }
}

private func number(_ amount: Double) -> String {
    amount.formatted(.number.precision(.fractionLength(0...2)).locale(.insights))
}

private func rubles(_ amount: Double) -> String {
    amount.formatted(.currency(code: "RUB").precision(.fractionLength(0...2)).locale(.insights))
}

private func kilometers(_ km: Int) -> String {
    "\(number(Double(km))) км"
}

private func consumption(_ amount: Double) -> String {
    "\(number(amount)) л/100 км"
}

private func decimal(_ text: String) -> Double? {
    scaled(text, digits: 3).map { Double($0) / 1000 }
}

private func monthLabel(_ date: Date) -> String {
    date.formatted(.dateTime.month(.wide).year().locale(.insights))
}

private func periodLabel(_ period: DateInterval) -> String {
    let lastDay = Calendar.insights.date(byAdding: .day, value: -1, to: period.end) ?? period.start
    let start = monthLabel(period.start)
    let end = monthLabel(lastDay)
    return start == end ? start : "\(start) – \(end)"
}

private func kindTitle(_ kind: Kind) -> String {
    switch kind {
    case .fuel: "Топливо"
    case .service: "Обслуживание"
    case .expense: "Прочее"
    case .mileage: "Пробег"
    }
}
