import GarageCore
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PassKit
#endif

private struct CardFields: FileDocument, Encodable {
    static let readableContentTypes = [UTType.json]
    let name: String
    let serial: UUID
    let km: Int

    init(car: Car, km: Int) {
        name = car.name
        serial = car.id
        self.km = km
    }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try JSONEncoder().encode(self))
    }
}

struct WalletView: View {
    let car: Car
    @Environment(Garage.self) private var garage
    @State private var exporting = false
    @State private var issue: String?
    #if os(iOS)
    @State private var importing = false
    @State private var pass: VehiclePass?
    #endif

    var body: some View {
        let km = Report(car: car, entries: garage.data.entries.filter { $0.carID == car.id }).currentKM
        Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Check-in", systemImage: "car.side.fill").font(.headline)
                    Text(car.name).font(.title.bold())
                    Text("\(km.formatted()) км").monospacedDigit()
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.white)
                .background(Color(red: 0.09, green: 0.17, blue: 0.30).gradient, in: .rect(cornerRadius: 18))
            }
            Section {
                Text("В файл попадут название, пробег и идентификатор автомобиля. Для добавления в Wallet потребуется подписать карточку сертификатом Pass Type ID на Mac.")
                Button("Экспортировать данные карточки", systemImage: "square.and.arrow.up") { exporting = true }
                #if os(iOS)
                Button("Открыть подписанную карточку", systemImage: "wallet.bifold") { importing = true }
                    .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "pkpass") ?? .data]) { result in
                        do {
                            let card = try PKPass(data: readFile(result.get(), limit: 5_242_880))
                            guard card.serialNumber == car.id.uuidString,
                                  card.passTypeIdentifier == "pass.tech.dadg.CheckIn",
                                  PKAddPassesViewController.canAddPasses(),
                                  let controller = PKAddPassesViewController(pass: card) else {
                                throw GarageError("Проверьте автомобиль и доступность Wallet на этом устройстве.")
                            }
                            pass = VehiclePass(controller: controller)
                        } catch { issue = error.localizedDescription }
                    }
                    .sheet(item: $pass) { $0 }
                #endif
                if let issue { Text(issue).foregroundStyle(.secondary) }
            }
        }.formStyle(.grouped)
        .fileExporter(isPresented: $exporting, document: CardFields(car: car, km: km),
                      contentType: .json, defaultFilename: "Check-in-card") { result in
            if case .failure(let error) = result { issue = error.localizedDescription }
        }
    }
}

#if os(iOS)
private struct VehiclePass: UIViewControllerRepresentable, Identifiable {
    let id = UUID()
    let controller: PKAddPassesViewController
    func makeUIViewController(context: Context) -> PKAddPassesViewController { controller }
    func updateUIViewController(_ controller: PKAddPassesViewController, context: Context) {}
}
#endif
