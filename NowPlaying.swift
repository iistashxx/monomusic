import SwiftUI

struct NowPlaying: View {
    let track: Track
    @EnvironmentObject private var model: Player
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var offset: CGFloat = 0
    @State private var deleting: Track?
    private let speeds: [Float] = [0.75, 1, 1.25, 1.5, 2]
    private var spring: Animation? { reduce ? nil : .spring(duration: 0.56, bounce: 0.13) }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let artworkHeight = max(120, h - (h < 585 ? 241 : 292))
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    cover(width: geo.size.width, height: artworkHeight)
                    HStack {
                        Brand(animated: model.playing)
                        Spacer()
                        GlassEffectContainer(spacing: 14) {
                            HStack(spacing: 10) {
                                Button { model.queueVisible = true } label: {
                                    Image(systemName: "list.bullet").frame(width: 29, height: 34)
                                }
                                .accessibilityLabel("Очередь")
                                menu
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .tint(.white)
                        }
                    }
                    .padding(.horizontal, 22).padding(.top, 8)
                }
                .frame(height: artworkHeight)
                VStack(spacing: 0) {
                    metadata
                    Spacer(minLength: 8)
                    Scrubber(track: track).id(track.id)
                        .task(id: track.id) { await model.requestWaveform(track) }
                    Spacer(minLength: 10)
                    transport(compact: h < 585)
                }
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .padding(.bottom, h < 585 ? 12 : 26)
            }
            .frame(width: geo.size.width, height: h)
        }
        .background(Color.ink.ignoresSafeArea())
        .confirmationDialog("Удалить трек из MONO?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { chosen in
            Button("Удалить", role: .destructive) { model.delete(chosen) }
            Button("Отмена", role: .cancel) {}
        } message: { chosen in
            Text("Копия «\(chosen.title)» будет удалена из медиатеки. Файл в «Файлах» останется.")
        }
        .sensoryFeedback(.selection, trigger: track.id)
    }

    private func cover(width: CGFloat, height: CGFloat) -> some View {
        let photo = Art.image(track)
        let side = min(width * 0.72, max(90, height - 90))
        return ZStack {
            Image(uiImage: photo).resizable().scaledToFill()
                .frame(width: width, height: height).clipped()
                .blur(radius: track.cover == nil ? 0 : 36)
                .scaleEffect(model.playing && !reduce ? 1.09 : 1.025)
                .opacity(track.cover == nil ? 1 : 0.65)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.52), location: 0),
                .init(color: .clear, location: 0.26),
                .init(color: .clear, location: 0.69),
                .init(color: .ink, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            if track.cover != nil {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: side * 0.09))
                    .shadow(color: .black.opacity(0.46), radius: 19, y: 12)
                    .scaleEffect(model.playing ? 1 : 0.91)
                    .offset(y: 20)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .id(track.id)
        .transition(.opacity.combined(with: .scale(scale: 0.94)))
        .rotation3DEffect(.degrees(Double(offset) * 0.1), axis: (x: 0, y: 1, z: 0))
        .offset(x: offset)
        .animation(spring, value: track.id)
        .animation(spring, value: model.playing)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 14).onChanged { v in
            if !reduce { offset = v.translation.width * 0.35 }
        }.onEnded { v in
            withAnimation(spring) {
                offset = 0
                if abs(v.translation.width) > 54 && abs(v.translation.width) > abs(v.translation.height) {
                    model.step(v.translation.width < 0 ? 1 : -1)
                }
            }
        })
    }

    private var metadata: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(track.title).font(.system(size: 32, weight: .semibold)).tracking(-1.3).minimumScaleFactor(0.74)
                Text(track.artist).font(.title3).foregroundStyle(.secondary)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            .id(track.id).transition(.opacity.combined(with: .offset(y: 9)))
            Button { model.favorite(track) } label: {
                Image(systemName: track.favorite ? "heart.fill" : "heart")
                    .font(.title3).foregroundStyle(track.favorite ? Color.signal : Color.white)
                    .frame(width: 44, height: 44)
                    .symbolEffect(.bounce, value: track.favorite)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel(track.favorite ? "Убрать из избранного" : "В избранное")
            .sensoryFeedback(.selection, trigger: track.favorite)
        }
    }

    private func transport(compact: Bool) -> some View {
        HStack(spacing: 0) {
            modeButton("shuffle", active: model.shuffled, label: "Перемешать") { model.shuffle() }
            Spacer(minLength: 2)
            Button { model.step(-1) } label: {
                Image(systemName: "backward.fill").font(.title2).frame(width: 42, height: 46)
            }.accessibilityLabel("Назад")
            Spacer(minLength: 2)
            Button { model.toggle() } label: {
                Image(systemName: model.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: compact ? 22 : 27, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(.black)
                    .frame(width: compact ? 44 : 58, height: compact ? 44 : 58)
            }
            .buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(.white)
            .accessibilityLabel(model.playing ? "Пауза" : "Воспроизвести")
            Spacer(minLength: 2)
            Button { model.step(1) } label: {
                Image(systemName: "forward.fill").font(.title2).frame(width: 42, height: 46)
            }.accessibilityLabel("Далее")
            Spacer(minLength: 2)
            modeButton(model.loop == .one ? "repeat.1" : "repeat", active: model.loop != .off, label: "Повтор") { model.cycle() }
                .accessibilityValue(model.loop == .one ? "Один трек" : model.loop == .all ? "Все треки" : "Выкл.")
        }
        .buttonStyle(.plain)
    }

    private func modeButton(_ symbol: String, active: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                .foregroundStyle(active ? Color.signal : Color.secondary)
                .frame(width: 38, height: 46)
                .overlay(alignment: .bottom) {
                    if active { Circle().fill(Color.signal).frame(width: 4, height: 4) }
                }
        }
        .sensoryFeedback(.selection, trigger: active)
        .accessibilityLabel(label)
    }

    private var menu: some View {
        Menu {
            Button("Название и обложка", systemImage: "photo") { model.edit() }
            Menu {
                ForEach(speeds, id: \.self) { value in
                    Button { model.rate(value) } label: {
                        if model.speed == value {
                            Label("\(value.formatted())×", systemImage: "checkmark")
                        } else { Text("\(value.formatted())×") }
                    }
                }
            } label: { Label("Скорость · \(model.speed.formatted())×", systemImage: "speedometer") }
            Menu {
                if let end = model.deadline {
                    Button("Выключить · до \(end.formatted(date: .omitted, time: .shortened))") { model.setSleep(0) }
                }
                ForEach([10, 20, 30, 45, 60], id: \.self) { n in
                    Button("\(n) мин") { model.setSleep(n) }
                }
            } label: { Label("Таймер сна", systemImage: model.deadline == nil ? "moon" : "moon.fill") }
            Button("Импорт музыки", systemImage: "square.and.arrow.up") { model.page = .add }
            Button("Удалить из медиатеки", systemImage: "trash", role: .destructive) { deleting = track }
        } label: {
            Image(systemName: "ellipsis").frame(width: 29, height: 34)
                .overlay(alignment: .bottom) {
                    if model.deadline != nil { Circle().fill(Color.signal).frame(width: 5, height: 5) }
                }
        }
        .accessibilityLabel("Настройки трека")
    }
}

struct Scrubber: View {
    let track: Track
    @EnvironmentObject private var model: Player
    @State private var scrub: Double?
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var progress: Double { scrub ?? min(1, model.position / max(track.duration, 0.01)) }
    private var seconds: Double { progress * track.duration }

    var body: some View {
        VStack(spacing: 4) {
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !model.playing || reduce)) { date in
                Canvas { context, size in
                    let count = track.waveform.isEmpty ? 88 : track.waveform.count
                    let spacing = size.width / CGFloat(count)
                    let time = date.date.timeIntervalSinceReferenceDate
                    for i in 0..<count {
                        let value = track.waveform.isEmpty ? 0.22 : Double(track.waveform[i])
                        let drift = model.playing && !reduce ? 0.94 + 0.06 * sin(time * 6 + Double(i) * 0.35) : 1.0
                        let h = max(3, size.height * CGFloat(value * drift) * 0.95)
                        let x = spacing * CGFloat(i)
                        let frame = CGRect(x: x, y: (size.height - h) / 2, width: spacing * 0.61, height: h)
                        let color: Color = x < size.width * progress ? .signal : .gray
                        context.fill(Path(roundedRect: frame, cornerRadius: 2), with: .color(color))
                    }
                    let handle = CGRect(x: (size.width - 3) * progress, y: 0, width: 3, height: size.height)
                    context.fill(Path(roundedRect: handle, cornerRadius: 2), with: .color(.white))
                }
            }
            .frame(height: 44)
            .scaleEffect(y: scrub == nil ? 1 : 1.18)
            .animation(.snappy, value: scrub == nil)
            .overlay {
                GeometryReader { g in
                    Color.clear.contentShape(Rectangle()).gesture(
                        DragGesture(minimumDistance: 0).onChanged { v in
                            scrub = min(1, max(0, Double(v.location.x / max(1, g.size.width))))
                        }.onEnded { _ in
                            model.seek(seconds)
                            scrub = nil
                        }
                    )
                }
            }
            HStack {
                Text(clock(seconds))
                Spacer()
                Text(clock(track.duration)).foregroundStyle(.secondary)
            }
            .font(.caption.monospacedDigit())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Перемотка")
        .accessibilityValue(clock(seconds))
        .accessibilityAdjustableAction { direction in
            model.seek(seconds + (direction == .increment ? 10 : -10))
        }
    }
}
