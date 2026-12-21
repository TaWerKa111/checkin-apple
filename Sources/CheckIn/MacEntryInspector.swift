#if os(macOS)
import GarageCore
import SwiftUI
import UniformTypeIdentifiers

struct MacEntryInspector: View {
    private enum NumberField: Hashable {
        case amount, volume, mileage, nextService

        var digits: Int {
            switch self {
            case .amount: 2
            case .volume: 3
            case .mileage, .nextService: 0
            }
        }
    }

    private let original: Entry
    @Binding private var modified: Bool
    @State private var showOptions = false
    @State private var discarding = false
    private let close: () -> Void
    @Environment(Garage.self) private var garage
    @Environment(\.colorScheme) private var scheme
    @State private var draft: EntryDraft
    @State private var hasEditedDraft = false
    @State private var dateWasChosen = false
    @FocusState private var focusedNumber: NumberField?
    @State private var error = ""
    @State private var editingDate = false
    @State private var showingDetails = false
    @State private var showingReceipt = false
    @State private var choosingImage = false
    @State private var deleting = false
    @State private var capture = QuickCaptureSession()
    @State private var dropTargeted = false
    @State private var compact = false

    init(entry: Entry, service: String?, modified: Binding<Bool>, close: @escaping () -> Void) {
        _modified = modified
        original = entry
        self.close = close
        _draft = State(initialValue: EntryDraft(entry: entry, service: service))
    }

    private var isNew: Bool { original.category.isEmpty }
    private var palette: MacPalette { MacPalette(scheme) }
    private var controlFill: Color { scheme == .light ? .black.opacity(0.054) : .white.opacity(0.075) }
    private var selectedFill: Color { scheme == .light ? .white : .white.opacity(0.16) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    dateButton.padding(.top, compact ? 8 : 22)
                    if draft.entry.kind != .mileage {
                        amountField.padding(.top, 3)
                    }
                    if draft.entry.kind == .fuel {
                        fuelGrades.padding(.vertical, compact ? 6 : 22)
                        fuelFields
                    } else {
                        otherFields.padding(.top, compact ? 8 : 22)
                    }
                    rule
                    receiptButton
                    if isNew { captureActions }
                    if capture.scanning { ProgressView("Распознаём чек…") }
                    if !capture.error.isEmpty {
                        Text(capture.error).font(.system(size: 13)).foregroundStyle(.red)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)

            if !error.isEmpty {
                Text(error)
                    .font(.system(size: 13))
                    .foregroundStyle(.red)
                    .padding(.bottom, 8)
            }
            Button { commit() } label: {
                HStack(spacing: 8) {
                    Text("Сохранить")
                    Text("⌘ ↩")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.16), in: .rect(cornerRadius: 6))
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
                .macPrimaryButton()
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(capture.isBusy)
            .padding(.top, 12)
        }
        .padding(compact ? 18 : 28)
        .onGeometryChange(for: Bool.self) { $0.size.height < 620 } action: { compact = $0 }
        .onChange(of: draft) { previous, current in
            let needsDate = isNew && !hasEditedDraft && !dateWasChosen && previous.entry.date == current.entry.date
            hasEditedDraft = true
            if needsDate { draft.entry.date = .now }
            modified = true
        }
        .alert("Отменить изменения?", isPresented: $discarding) {
            Button("Не сохранять", role: .destructive) { close() }
            Button("Продолжить ввод", role: .cancel) {}
        }
        .macPanel(radius: 31)
        .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.jpeg, .png, .heic],
                      onCompletion: capture.importReceipt)
        .onDrop(of: [.fileURL, .image], isTargeted: $dropTargeted, perform: dropReceipt)
        .overlay {
            if dropTargeted && !capture.isBusy {
                RoundedRectangle(cornerRadius: 31)
                    .strokeBorder(palette.blue, style: StrokeStyle(lineWidth: 2, dash: [5, 5]))
                    .allowsHitTesting(false)
            }
        }
        .quickCapture(capture, garage: garage, isNew: isNew) { proposal in
            if proposal.isRepeat || proposal.fields.date != nil { dateWasChosen = true }
            proposal.apply(to: &draft)
            error = ""
        }
        .alert("Удалить запись?", isPresented: $deleting) {
            Button("Удалить", role: .destructive) { commit(delete: true) }
            Button("Отмена", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { showOptions = true } label: {
                HStack(spacing: 8) {
                    glyph(draft.entry.kind.icon, size: 17, color: palette.blue)
                        .frame(width: 39, height: 39)
                        .background(palette.blue.opacity(0.1), in: .circle)
                    Text(draft.entry.kind.macName)
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(palette.ink)
                }
            }
            .buttonStyle(.plain)
            .help("Тип, детали и действия с записью")
            .popover(isPresented: $showOptions) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Kind.allCases, id: \.self) { kind in
                        Button(kind.macName, systemImage: kind.icon) {
                            showOptions = false
                            guard draft.entry.kind != kind else { return }
                            draft.entry.kind = kind
                            draft.entry.category = ""
                            modified = true
                        }
                    }
                    Divider()
                    Button("Детали записи…", systemImage: "slider.horizontal.3") {
                        showOptions = false
                        showingDetails = true
                    }
                    if !isNew {
                        Button("Удалить запись…", systemImage: "trash", role: .destructive) {
                            showOptions = false
                            deleting = true
                        }
                    }
                }.buttonStyle(.plain).padding(16).frame(width: 210)
            }
            .fixedSize()
            .accessibilityHint("Тип, детали и действия с записью")
            .popover(isPresented: $showingDetails, arrowEdge: .bottom) { details }

            Spacer()
            Button {
                if modified { discarding = true } else { close() }
            } label: {
                glyph("xmark", size: 14, color: palette.steel)
                    .frame(width: 31, height: 31)
                    .background(controlFill, in: .circle)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Закрыть")
        }
        .frame(height: 39)
    }

    private var dateButton: some View {
        Button {
            editingDate = true
        } label: {
            HStack(spacing: 8) {
                Text(dateLabel).font(.system(size: 14, weight: .medium))
                glyph("chevron.down", size: 10, color: palette.steel)
            }
            .foregroundStyle(palette.steel)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $editingDate, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                DatePicker("Дата и время", selection: Binding(
                    get: { draft.entry.date },
                    set: {
                        dateWasChosen = true
                        draft.entry.date = $0
                    }
                ), displayedComponents: [.date, .hourAndMinute])
                Button("Готово") { editingDate = false }
            }
            .environment(\.locale, Locale(identifier: "ru_RU"))
            .padding(16)
        }
    }

    private var dateLabel: String {
        let locale = Locale(identifier: "ru_RU")
        let time = draft.entry.date.formatted(.dateTime.hour().minute().locale(locale))
        if Calendar.current.isDateInToday(draft.entry.date) { return "Сегодня, " + time }
        let date = draft.entry.date.formatted(.dateTime.day().month().year().locale(locale))
        return date + ", " + time
    }

    private var amountField: some View {
        let amount = numberText($draft.amount, field: .amount)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(amount.wrappedValue.isEmpty ? "0" : amount.wrappedValue)
                .hidden()
                .accessibilityHidden(true)
                .lineLimit(1)
                .frame(minWidth: amount.wrappedValue.isEmpty || focusedNumber == .amount ? 112 : nil, alignment: .leading)
                .overlay {
                    TextField("Сумма", text: amount, prompt: Text("0").foregroundStyle(palette.steel))
                        .textFieldStyle(.plain)
                        .focused($focusedNumber, equals: .amount)
                        .foregroundStyle(palette.ink)
                }
                .font(.system(size: compact ? 36 : 48, weight: .semibold))
                .padding(.trailing, 2)
            Text("₽")
                .font(.system(size: compact ? 25 : 34, weight: .medium))
                .foregroundStyle(palette.steel)
        }
    }

    private var fuelGrades: some View {
        let standardGrades = QuickCaptureParser.fuelGrades
        let legacyGrade = draft.entry.fuelGrade.flatMap { standardGrades.contains($0) ? nil : $0 }
        let grades = standardGrades + (legacyGrade.map { [$0] } ?? [])
        return HStack(spacing: 4) {
            ForEach(grades, id: \.self) { grade in
                let selected = draft.entry.fuelGrade == grade
                Button {
                    draft.entry.fuelGrade = selected ? nil : grade
                } label: {
                    Text(grade)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(selected ? palette.blue : palette.steel)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(selected ? selectedFill : .clear, in: .capsule)
                        .shadow(color: .black.opacity(selected ? 0.1 : 0), radius: 3, y: 2)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(controlFill, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Марка топлива")
    }

    private var fuelFields: some View {
        Group {
            field("drop", "Объём", $draft.volume, "л", number: .volume)
            rule
            HStack {
                rowLabel("rublesign.circle", "Цена за литр", secondary: true)
                Spacer()
                Text(draft.pricePerLitre ?? "—")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.steel)
            }
            .frame(height: compact ? 35 : 51)
            rule
            field("speedometer", "Пробег", $draft.mileage, "км", number: .mileage)
            rule
            HStack {
                rowLabel("fuelpump", "Полный бак")
                Spacer()
                Button { draft.entry.fullTank.toggle() } label: {
                    Capsule().fill(draft.entry.fullTank ? Color(studio: 0x287efa) : palette.steel.opacity(0.45))
                        .frame(width: 38, height: 23)
                        .overlay(alignment: draft.entry.fullTank ? .trailing : .leading) {
                            Circle().fill(.white).frame(width: 19, height: 19).padding(2)
                        }
                }.buttonStyle(.plain).accessibilityLabel("Полный бак")
                    .accessibilityValue(draft.entry.fullTank ? "Да" : "Нет")
            }
            .frame(height: compact ? 35 : 54)
        }
    }

    private var otherFields: some View {
        Group {
            field("speedometer", "Пробег", $draft.mileage, "км", number: .mileage)
            if draft.entry.kind == .service {
                rule
                field("wrench.and.screwdriver", "Следующее ТО", $draft.nextService, "км", number: .nextService)
            }
        }
    }

    private var receiptButton: some View {
        Button {
            if draft.entry.receipt == nil { choosingImage = true }
            else { showingReceipt = true }
        } label: {
            HStack {
                glyph("doc.viewfinder", size: 17, color: palette.blue).frame(width: 24)
                Text(draft.entry.receipt == nil ? "Прикрепить чек" : "Открыть чек")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.blue)
                Spacer()
                glyph(draft.entry.receipt == nil ? "plus" : "chevron.right", size: 15, color: palette.blue)
            }
            .frame(height: compact ? 35 : 54)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(capture.isBusy)
        .popover(isPresented: $showingReceipt, arrowEdge: .trailing) {
            if let receipt = draft.entry.receipt {
                VStack(alignment: .leading, spacing: 12) {
                    if let source = CGImageSourceCreateWithData(receipt as CFData, nil),
                       let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                        Image(decorative: image, scale: 2).resizable().scaledToFit().frame(maxHeight: 180)
                    }
                    Button("Распознать поля чека", systemImage: "text.viewfinder") {
                        showingReceipt = false
                        capture.readReceipt(receipt)
                    }
                    .disabled(capture.isBusy)
                    Button("Удалить чек", systemImage: "trash", role: .destructive) {
                        draft.entry.receipt = nil
                        showingReceipt = false
                    }
                }
                .padding(16)
                .frame(width: 275)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            if draft.entry.kind != .mileage {
                TextField("Категория", text: $draft.entry.category, prompt: Text(draft.entry.kind.macName))
            }
            if draft.entry.kind == .fuel {
                Toggle("Пропущена предыдущая заправка", isOn: $draft.entry.missedFill)
            }
            TextField("Заметки", text: $draft.entry.note, axis: .vertical)
                .lineLimit(2...6)
            Button("Готово") { showingDetails = false }
        }
        .padding(16)
        .frame(width: 300)
    }

    private var rule: some View { Rectangle().fill(palette.line).frame(height: 1) }

    private func numberText(_ value: Binding<String>, field: NumberField) -> Binding<String> {
        Binding(
            get: { EntryDraft.numericFieldText(value.wrappedValue, digits: field.digits, grouped: focusedNumber != field) },
            set: { value.wrappedValue = $0 }
        )
    }

    private func field(
        _ icon: String, _ label: String, _ value: Binding<String>, _ unit: String, number: NumberField
    ) -> some View {
        HStack {
            rowLabel(icon, label)
            Spacer()
            TextField(label, text: numberText(value, field: number), prompt: Text(" "))
                .textFieldStyle(.plain)
                .focused($focusedNumber, equals: number)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(palette.ink)
                .frame(width: 134)
            Text(unit)
                .font(.system(size: 15))
                .foregroundStyle(palette.steel)
        }
        .frame(height: compact ? 35 : 53)
    }

    private func rowLabel(_ icon: String, _ label: String, secondary: Bool = false) -> some View {
        HStack {
            glyph(icon, size: 17, color: palette.steel).frame(width: 24)
            Text(label)
                .font(.system(size: 15, weight: secondary ? .regular : .medium))
                .foregroundStyle(secondary ? palette.steel : palette.ink)
        }
    }

    private func glyph(_ icon: String, size: CGFloat, color: Color) -> some View {
        Image(systemName: icon)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }

    private var captureActions: some View {
        HStack {
            Button("Из текста", systemImage: "text.badge.plus") { capture.startText() }
            ContinuityReceipt(capture: capture).frame(width: 25, height: 22)
            Spacer()
            if let previous = EntryDraft.lastFill(for: draft.entry.carID, in: garage.data.entries) {
                Button("Повторить заправку", systemImage: "arrow.counterclockwise") {
                    capture.repeatFill(previous)
                }
                .help("Повторить последнюю заправку")
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(palette.blue)
        .buttonStyle(.plain)
        .disabled(capture.isBusy)
        .padding(.vertical, compact ? 3 : 6)
    }

    private func dropReceipt(_ providers: [NSItemProvider]) -> Bool {
        guard !capture.isBusy, let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, error in
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                    Task { @MainActor in capture.error = error?.localizedDescription ?? "Не удалось открыть файл." }
                    return
                }
                let result = Result { try readFile(url, limit: QuickCaptureSession.imageLimit) }
                Task { @MainActor in
                    switch result {
                    case .success(let data): capture.readReceipt(data)
                    case .failure(let error): capture.error = error.localizedDescription
                    }
                }
            }
            return true
        }
        guard let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else {
            return false
        }
        _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, error in
            Task { @MainActor in
                if let data { capture.readReceipt(data) }
                else { capture.error = error?.localizedDescription ?? "Не удалось открыть изображение." }
            }
        }
        return true
    }

    private func commit(delete: Bool = false) {
        var data = garage.data
        let index = data.entries.firstIndex(of: original)
        guard isNew || index != nil else {
            error = "Запись изменилась. Откройте её снова."
            return
        }
        do {
            if delete {
                if let index { data.entries.remove(at: index) }
            } else {
                var updated = try draft.committed(defaultCategory: draft.entry.kind.macName)
                if isNew && !hasEditedDraft && !dateWasChosen { updated.date = .now }
                if let index { data.entries[index] = updated }
                else { data.entries.append(updated) }
            }
            try garage.save(data)
            close()
        } catch { self.error = error.localizedDescription }
    }
}
#endif
