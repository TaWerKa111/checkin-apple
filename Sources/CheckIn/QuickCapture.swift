import GarageCore
import SwiftUI
import Vision

enum QuickCaptureProposal {
    case fields(QuickCaptureFields, receipt: Data? = nil)
    case previous(Entry)

    var fields: QuickCaptureFields {
        switch self {
        case .fields(let fields, _): fields
        case .previous(let entry):
            QuickCaptureFields(kind: .fuel, kopecks: entry.kopecks, milliliters: entry.milliliters, fuelGrade: entry.fuelGrade)
        }
    }

    var isRepeat: Bool {
        if case .previous = self { return true }
        return false
    }

    func apply(to draft: inout EntryDraft) {
        switch self {
        case .fields(let fields, let receipt):
            draft.applyCapture(fields)
            if let receipt { draft.entry.receipt = receipt }
        case .previous(let entry): draft.repeatFill(entry)
        }
    }
}

@MainActor @Observable
final class QuickCaptureSession {
    nonisolated static let imageLimit = 5_242_880

    var isPresented = false
    var text = ""
    var proposal: QuickCaptureProposal?
    var error = ""
    private(set) var scanning = false

    var isBusy: Bool { scanning || isPresented }

    func startText(_ text: String = "") {
        guard !isBusy else { return }
        error = ""
        self.text = text
        proposal = nil
        if !text.isEmpty { parseText() }
        isPresented = true
    }

    func parseText() {
        let fields = QuickCaptureParser.text(text)
        if fields.isEmpty {
            error = "Не удалось распознать поля. Уточните описание."
        } else {
            proposal = .fields(fields)
            error = ""
        }
    }

    func repeatFill(_ entry: Entry) {
        guard !isBusy else { return }
        error = ""
        proposal = .previous(entry)
        isPresented = true
    }

    func importReceipt(_ result: Result<URL, Error>) {
        do { readReceipt(try readFile(result.get(), limit: Self.imageLimit)) }
        catch {
            if (error as NSError).code != NSUserCancelledError { self.error = error.localizedDescription }
        }
    }

    func readReceipt(_ image: Data) {
        guard !isBusy else { return }
        error = ""
        guard image.count <= Self.imageLimit,
              let source = CGImageSourceCreateWithData(image as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            error = "Выберите изображение чека до 5 МБ."
            return
        }
        scanning = true
        Task {
            defer { scanning = false }
            do {
                let fields = try await Task.detached(priority: .userInitiated) {
                    try Self.recognize(image)
                }.value
                proposal = .fields(fields, receipt: image)
                isPresented = true
            } catch {
                self.error = "Не удалось распознать чек. " + error.localizedDescription
                proposal = .fields(QuickCaptureFields(), receipt: image)
                isPresented = true
            }
        }
    }

    private nonisolated static func recognize(_ image: Data) throws -> QuickCaptureFields {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = try request.supportedRecognitionLanguages()
        request.recognitionLanguages = ["ru-RU", "en-US"].filter { supported.contains($0) }
        request.usesLanguageCorrection = false

        let source = CGImageSourceCreateWithData(image as CFData, nil)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        try VNImageRequestHandler(data: image, orientation: orientation).perform([request])

        let observations = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var rows: [[VNRecognizedTextObservation]] = []
        for observation in observations {
            let box = observation.boundingBox
            if let last = rows.last?.first?.boundingBox,
               abs(last.midY - box.midY) <= min(last.height, box.height) * 0.5 {
                rows[rows.count - 1].append(observation)
            } else {
                rows.append([observation])
            }
        }
        let text = rows.map { row in
            row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: " ")
        }.joined(separator: "\n")
        return QuickCaptureParser.receipt(text)
    }
}

extension View {
    func quickCapture(_ capture: QuickCaptureSession, garage: Garage, isNew: Bool,
                      apply: @escaping (QuickCaptureProposal) -> Void) -> some View {
        modifier(QuickCaptureReview(capture: capture, garage: garage, isNew: isNew, apply: apply))
    }
}

private struct QuickCaptureReview: ViewModifier {
    @Bindable var capture: QuickCaptureSession
    var garage: Garage
    var isNew: Bool
    var apply: (QuickCaptureProposal) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear(perform: takePendingCapture)
            .onChange(of: garage.pendingCapture) { takePendingCapture() }
            .onChange(of: garage.pendingReceipt) { takePendingCapture() }
            .sheet(isPresented: $capture.isPresented, onDismiss: takePendingCapture) {
                NavigationStack {
                    Form {
                        if let proposal = capture.proposal {
                            review(proposal)
                        } else {
                            TextField("Описание", text: $capture.text,
                                      prompt: Text("Вчера заправился на 3500, 95-й, пробег 124500"),
                                      axis: .vertical)
                                .lineLimit(3...6)
                        }
                        if !capture.error.isEmpty { Text(capture.error).foregroundStyle(.red) }
                    }
                    .formStyle(.grouped)
                    .navigationTitle(capture.proposal == nil ? "Новая запись из текста" : "Проверка данных")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Отмена") { capture.isPresented = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            if let proposal = capture.proposal {
                                Button(proposal.fields.isEmpty ? "Прикрепить чек" : "Применить") {
                                    apply(proposal)
                                    capture.isPresented = false
                                }
                            } else {
                                Button("Распознать") { capture.parseText() }
                                    .disabled(capture.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                    }
                }
                #if os(macOS)
                .frame(width: 410, height: 370)
                #endif
            }
    }

    private func takePendingCapture() {
        guard isNew, !capture.isBusy else { return }
        if let text = garage.pendingCapture {
            garage.pendingCapture = nil
            capture.startText(text)
        } else if let receipt = garage.pendingReceipt {
            garage.pendingReceipt = nil
            capture.readReceipt(receipt)
        }
    }

    private func review(_ proposal: QuickCaptureProposal) -> some View {
        let fields = proposal.fields
        let decimalStyle = Decimal.FormatStyle.number.locale(Locale(identifier: "ru_RU"))
        return Group {
            if let date = fields.date {
                LabeledContent("Дата", value: date.formatted(.dateTime.day().month().year().hour().minute()))
            }
            if let total = fields.kopecks {
                LabeledContent("Сумма", value: (Decimal(total) / 100).formatted(decimalStyle) + " ₽")
            }
            if let volume = fields.milliliters {
                LabeledContent("Объём", value: (Decimal(volume) / 1_000).formatted(decimalStyle) + " л")
            }
            if let grade = fields.fuelGrade { LabeledContent("Марка топлива", value: grade) }
            if let rate = fields.pricePerLitreKopecks {
                LabeledContent("Цена за литр", value: (Decimal(rate) / 100).formatted(decimalStyle) + " ₽")
            }
            if let odometer = fields.odometer { LabeledContent("Пробег", value: odometer.formatted() + " км") }

            if fields.isEmpty {
                Text("Поля чека не распознаны. Их можно ввести вручную.")
            } else if proposal.isRepeat {
                Text("Будет использована текущая дата. Введите новый пробег перед сохранением.")
            } else {
                Text("После применения проверьте и при необходимости исправьте данные перед сохранением.")
            }
        }
    }
}
