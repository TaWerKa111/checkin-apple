import SwiftUI

struct WelcomeTour: View {
    let add: () -> Void
    let settings: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @State private var step = 0

    private struct Page {
        let title: String
        let detail: String
        let icon: String
    }
    private let pages = [
        Page(title: "Ваш личный гараж", detail: "Начните с названия и пробега. Добавьте фотографию, а Check-in предложит убрать фон прямо на устройстве.", icon: "car.side.fill"),
        Page(title: "Запись за несколько секунд", detail: "Прикрепите чек или напишите «вчера заправился на 3500». Проверьте поля и сохраните. В разделе «Сервис» укажите дату или пробег следующего ТО.", icon: "text.viewfinder"),
        Page(title: "Данные под вашим контролем", detail: Garage.supportsCloud
             ? "Гараж хранится на устройстве. В настройках можно включить личный iCloud или восстановить зашифрованную копию."
             : "Эта сборка хранит гараж только на устройстве. Сохраните зашифрованную копию в настройках и держите ключ отдельно.", icon: "lock.shield.fill")
    ]
    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(spacing: 15) {
                    CarArt(studioMode: true)
                        .frame(maxWidth: 560, maxHeight: min(260, max(105, bounds.size.height * 0.34)))
                        .accessibilityHidden(true)
                    HStack(spacing: 6) {
                        ForEach(pages.indices, id: \.self) { i in
                            Capsule().fill(i == step ? GaragePalette(scheme).action : Color.secondary.opacity(0.24))
                                .frame(width: i == step ? 22 : 7, height: 7)
                        }
                    }.accessibilityLabel("Шаг \(step + 1) из \(pages.count)")
                    VStack(spacing: 10) {
                        Label(pages[step].title, systemImage: pages[step].icon).font(.title2.bold())
                        Text(pages[step].detail).font(.body).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }.id(step).multilineTextAlignment(.center).frame(maxWidth: 420, minHeight: 100)
                    HStack {
                        if step > 0 {
                            Button("Назад") { move(-1) }.buttonStyle(.borderless)
                        }
                        if step < pages.count - 1 {
                            Button("Далее") { move(1) }.buttonStyle(.borderedProminent).controlSize(.large)
                        }
                        Button("Добавить автомобиль", action: add)
                            .buttonStyle(.bordered).controlSize(.large).keyboardShortcut("n")
                    }
                    Button("Синхронизация и резервные копии", action: settings).buttonStyle(.borderless)
                }.padding(20).frame(maxWidth: .infinity).frame(minHeight: bounds.size.height)
            }
        }
        .background {
            #if os(macOS)
            StudioBackdrop()
            #else
            Color.clear.garageCanvas(scheme)
            #endif
        }
    }

    private func move(_ offset: Int) {
        withAnimation(reduced ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.16)) { step += offset }
    }
}
