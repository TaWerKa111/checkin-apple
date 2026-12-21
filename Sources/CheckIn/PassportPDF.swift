import CoreText
import GarageCore
import SwiftUI
import UniformTypeIdentifiers

struct PassportExportView: View {
    let car: Car
    let biography: VehicleBiography
    @Environment(\.dismiss) private var dismiss
    @State private var options = PassportPDF.Options()
    @State private var document: PassportPDF?
    @State private var exporting = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Название автомобиля", isOn: $options.includeName)
                    Toggle("VIN", isOn: $options.includeVIN).disabled(car.passport?.specifications.vin == nil)
                    Toggle("Пробег", isOn: $options.includeMileage)
                    Toggle("Биография", isOn: $options.includeHistory)
                } header: {
                    Text("Включить в PDF")
                } footer: {
                    Text("В PDF входят технические характеристики. Биография содержит до 200 последних событий с датами и типами. Фото, заметки, владельцы и номера документов исключены.")
                }
                if let failure { Text(failure).foregroundStyle(.red) }
                Button("Сохранить PDF", systemImage: "doc.badge.arrow.up") {
                    do {
                        failure = nil
                        document = try PassportPDF(car: car, biography: biography, options: options)
                        exporting = true
                    } catch {
                        failure = error.localizedDescription
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("PDF для продажи")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .fileExporter(isPresented: $exporting, document: document, contentType: .pdf,
                          defaultFilename: "Паспорт автомобиля") { result in
                if case let .failure(error) = result { failure = error.localizedDescription }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 350)
        #endif
    }
}

private struct PassportPDF: FileDocument {
    struct Options {
        var includeName = false
        var includeVIN = false
        var includeMileage = true
        var includeHistory = false
    }

    static let readableContentTypes = [UTType.pdf]
    let data: Data

    init(car: Car, biography: VehicleBiography, options: Options) throws {
        let text = NSMutableAttributedString()
        func line(_ value: String, size: CGFloat = 12, bold: Bool = false) {
            let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
            text.append(NSAttributedString(string: value + "\n", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.13, alpha: 1)
            ]))
        }

        line("Паспорт автомобиля", size: 26, bold: true)
        if options.includeName { line(String(car.name.prefix(256)), size: 16, bold: true) }
        if options.includeMileage { line("Пробег: \(passportNumber(biography.currentKM)) км") }
        line("")
        if let specs = car.passport?.specifications {
            for field in PassportField.allCases where field != .vin || options.includeVIN {
                if let value = field.value(in: specs) { line("\(field.title): \(value)") }
            }
        }
        if options.includeHistory, !biography.moments.isEmpty {
            line("")
            line("Биография", size: 18, bold: true)
            for moment in biography.moments.prefix(200) {
                let category: String
                switch moment.source {
                case let .record(_, kind): category = kind.title
                case .service: category = "Сервис"
                case .mileage: category = "Рубеж пробега"
                }
                var value = "\(passportDate(moment.date))  ·  \(category)"
                if options.includeMileage, let km = moment.odometer { value += "  ·  \(passportNumber(km)) км" }
                line(value)
            }
        }

        let output = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: &page, [kCGPDFContextTitle: "Паспорт автомобиля"] as CFDictionary) else {
            throw GarageError("Не удалось создать PDF.")
        }
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: page.insetBy(dx: 48, dy: 48), transform: nil)
        var offset = 0
        while offset < text.length {
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
            let length = CTFrameGetVisibleStringRange(frame).length
            guard length > 0 else { throw GarageError("Не удалось разместить текст в PDF.") }
            context.beginPDFPage(nil)
            CTFrameDraw(frame, context)
            context.endPDFPage()
            offset += length
        }
        context.closePDF()
        data = output as Data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw GarageError("Не удалось открыть PDF.") }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
