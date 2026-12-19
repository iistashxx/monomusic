import SwiftUI
import UniformTypeIdentifiers
import UIKit

@main
struct MONOApp: App {
    @StateObject private var player = Player()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(player)
                .preferredColorScheme(.dark)
                .tint(.signal)
        }
    }
}

extension Color {
    static let signal = Color(red: 1, green: 0.245, blue: 0.205)
    static let ink = Color(red: 0.047, green: 0.047, blue: 0.055)
}

struct RootView: View {
    @EnvironmentObject private var model: Player
    @State private var pickedURLs: [URL] = []
    @State private var pickerClosed = true
    @Environment(\.scenePhase) private var phase
    @AppStorage("introFinished") private var seen = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        ZStack {
            Color.ink.ignoresSafeArea()
            if !seen && model.tracks.isEmpty {
                Welcome(intro: true) { seen = true }
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
            } else {
                TabView(selection: $model.page) {
                    Tab("Плеер", systemImage: "waveform", value: Page.player) {
                        if let current = model.current {
                            NowPlaying(track: current)
                        } else {
                            Welcome(intro: false) {}
                        }
                    }
                    Tab("Медиатека", systemImage: "books.vertical.fill", value: Page.library) {
                        LibraryView()
                    }
                    Tab("Импорт", systemImage: "square.and.arrow.up", value: Page.add) {
                        ImportView()
                    }
                }
                .transition(.opacity)
            }
            if model.preparing {
                Color.black.opacity(0.35).ignoresSafeArea()
                HStack(spacing: 14) {
                    ProgressView().tint(.white)
                    Text(model.importStatus).font(.headline)
                }
                .padding(22)
                .glassEffect(.regular, in: Capsule())
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(reduce ? nil : .spring(duration: 0.62, bounce: 0.12), value: seen)
        .animation(reduce ? nil : .easeInOut(duration: 0.3), value: model.preparing)
        .onChange(of: model.tracks.isEmpty) { _, empty in if !empty { seen = true } }
        .onChange(of: phase) { _, next in if next == .active { model.checkSleep() } }
        .onChange(of: model.picking) { _, visible in
            if visible { pickerClosed = false }
        }
        .sheet(isPresented: $model.picking, onDismiss: {
            pickerClosed = true
            completePicking()
        }) {
            LocalAudioPicker { urls in
                pickedURLs = urls
                model.picking = false
                if pickerClosed { completePicking() }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $model.batch) { batch in
            TrackEditor(batch: batch)
                .interactiveDismissDisabled()
                .presentationDetents([.large])
        }
        .sheet(isPresented: $model.queueVisible) {
            QueueView().presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .alert("MONO", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("Хорошо") { model.problem = nil }
        } message: { Text(model.problem ?? "") }
    }

    // Present the editor only after Files has finished dismissing.
    private func completePicking() {
        let files = pickedURLs
        pickedURLs = []
        if !files.isEmpty { model.importFiles(files) }
    }
}

private struct LocalAudioPicker: UIViewControllerRepresentable {
    let finish: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let formats = ["mp3", "m4a", "aac", "wav", "flac", "aiff", "aif", "caf"]
        var supported: [UTType] = [.audio]
        for ext in formats {
            if let type = UTType(filenameExtension: ext), !supported.contains(type) {
                supported.append(type)
            }
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: supported, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = true
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let finish: ([URL]) -> Void
        private var delivered = false
        init(finish: @escaping ([URL]) -> Void) { self.finish = finish }
        private func deliver(_ urls: [URL]) {
            guard !delivered else { return }
            delivered = true
            finish(urls)
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            deliver(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            deliver([])
        }
    }
}

struct Brand: View {
    var animated = true
    var body: some View {
        HStack(spacing: 10) {
            Bars(animated: animated)
            Text("MONO").font(.system(size: 19, weight: .bold)).tracking(2.1)
        }
        .accessibilityElement(children: .combine)
    }
}

struct Bars: View {
    var animated: Bool
    var color: Color = .signal
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animated || reduce)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { i in
                    let h: Double = [13, 26, 19, 10][i]
                    let factor = animated && !reduce ? 0.85 + 0.25 * sin(time * 5 + Double(i) * 1.6) : 1
                    Capsule().fill(color).frame(width: 4, height: h * factor)
                }
            }
            .rotationEffect(.degrees(9))
        }
        .frame(width: 26, height: 29)
        .accessibilityHidden(true)
    }
}

struct Vinyl: View {
    let second: Bool
    @State private var spin = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height) * 0.76
            ZStack {
                Circle().fill(Color.signal.opacity(0.26)).blur(radius: 46).frame(width: s, height: s)
                ring.frame(width: s * 1.16, height: s * 1.16)
                    .rotationEffect(.degrees(reduce ? 0 : spin))
                    .opacity(second ? 0.12 : 1)
                ZStack {
                    Circle().fill(AngularGradient(colors: [.black, .white.opacity(0.42), .black, .gray.opacity(0.24), .black, .white.opacity(0.45), .black, .gray.opacity(0.28), .black], center: .center))
                        .background(.black, in: Circle())
                    Canvas { context, size in
                        let area = CGRect(origin: .zero, size: size)
                        for i in 0..<62 {
                            let delta = size.width * (0.008 + CGFloat(i) * 0.005)
                            let groove = Path(ellipseIn: area.insetBy(dx: delta, dy: delta))
                            context.stroke(groove, with: .color(.black.opacity(0.62)), lineWidth: i % 14 == 0 ? 2 : 0.6)
                        }
                    }
                    Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1)
                    ZStack {
                        Circle().fill(LinearGradient(colors: [.orange, .signal, .red], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Circle().strokeBorder(.white.opacity(0.4)).padding(5)
                        Bars(animated: false, color: .white).scaleEffect(0.7).offset(y: -s * 0.082)
                        Circle().fill(.black).frame(width: s * 0.028)
                        Text("MONO").font(.system(size: max(8, s * 0.036), weight: .bold)).tracking(1).offset(y: s * 0.085)
                    }
                    .frame(width: s * 0.34, height: s * 0.34)
                    .rotationEffect(.degrees(reduce ? 0 : spin))
                }
                .frame(width: s, height: s)
                .shadow(color: .black.opacity(0.7), radius: 15, y: 15)
                .rotationEffect(.degrees(second ? 72 : 0))
                .scaleEffect(second ? 0.84 : 1)
                .offset(x: second ? s * 0.21 : 0)
                Image("Horizon0").resizable().scaledToFill()
                    .frame(width: s * 0.84, height: s * 0.84)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.22)))
                    .shadow(radius: 14, y: 8)
                    .rotationEffect(.degrees(second ? -7 : -28))
                    .offset(x: -s * 0.17)
                    .scaleEffect(second ? 1 : 0.48)
                    .opacity(second ? 1 : 0)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear {
            if !reduce { withAnimation(.linear(duration: 17).repeatForever(autoreverses: false)) { spin = 360 } }
        }
        .accessibilityHidden(true)
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.34), style: StrokeStyle(lineWidth: 5, dash: [1, 6]))
            Circle().inset(by: 11).stroke(.white.opacity(0.23))
                .overlay(alignment: .leading) { Circle().fill(Color.signal).frame(width: 8).offset(x: 7) }
        }
    }
}

struct Welcome: View {
    let intro: Bool
    let finish: () -> Void
    @EnvironmentObject private var model: Player
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var ready = false
    @State private var entered = false
    @Namespace private var ns
    private var second: Bool { ready || !intro }
    private var motion: Animation? { reduce ? nil : .spring(duration: 0.85, bounce: 0.14) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Brand()
                Spacer()
                if intro {
                    Button(second ? "Позже" : "Пропустить", action: finish)
                        .buttonStyle(.glass).tint(.white).font(.subheadline)
                }
            }
            Vinyl(second: second)
                .scaleEffect(entered ? 1 : 0.58)
                .rotationEffect(.degrees(entered ? 0 : -40))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 28).onEnded { v in
                    if intro { withAnimation(motion) { ready = v.translation.width < 0 } }
                })
            VStack(alignment: .leading, spacing: 12) {
                if second {
                    Text(intro ? "Первая песня" : "Добавь музыку")
                        .font(.system(size: 39, weight: .semibold)).tracking(-1.6).minimumScaleFactor(0.7).lineLimit(1)
                    Text("Выбери трек из «Файлов». Название и обложку можно изменить перед добавлением.")
                        .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 0) {
                        Text("Привет").tracking(-3)
                        Text("!").foregroundStyle(Color.signal)
                    }.font(.system(size: 61, weight: .semibold))
                    Text("Добро пожаловать в MONO").font(.title3).foregroundStyle(.secondary)
                }
            }
            .id(second)
            .transition(.opacity.combined(with: .offset(y: 22)))
            .padding(.bottom, 12)
            GlassEffectContainer(spacing: 14) {
                HStack(spacing: 12) {
                    if intro && second {
                        Button { withAnimation(motion) { ready = false } } label: {
                            Image(systemName: "chevron.left").frame(width: 27, height: 38)
                        }
                        .buttonStyle(.glass).buttonBorderShape(.circle).tint(.white)
                        .glassEffectID("back", in: ns).accessibilityLabel("Назад")
                    }
                    Button {
                        if second { model.picking = true }
                        else { withAnimation(motion) { ready = true } }
                    } label: {
                        Label(second ? "Выбрать песню" : "Начать", systemImage: second ? "plus" : "play.fill")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 40).foregroundStyle(.black)
                    }
                    .buttonStyle(.glassProminent).tint(.white).glassEffectID("go", in: ns)
                }
            }
            if intro {
                HStack(spacing: 6) {
                    ForEach(0..<2, id: \.self) { i in
                        let active = (i == 1) == second
                        Capsule().fill(active ? Color.signal : Color.gray).frame(width: active ? 25 : 6, height: 5)
                    }
                }.frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 18)
        .opacity(entered ? 1 : 0)
        .background {
            RadialGradient(colors: [Color.signal.opacity(0.18), .ink], center: UnitPoint(x: 0.52, y: 0.34), startRadius: 0, endRadius: 365)
                .background(Color.ink).ignoresSafeArea()
        }
        .onAppear { withAnimation(motion) { entered = true } }
    }
}
