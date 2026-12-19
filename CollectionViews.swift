import SwiftUI
import PhotosUI

struct LibraryView: View {
    @EnvironmentObject private var model: Player
    @State private var query = ""
    @State private var favorites = false
    private var results: [Track] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.tracks.filter {
            (!favorites || $0.favorite) && (q.isEmpty || ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(q))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Фильтр", selection: $favorites) {
                        Text("Все").tag(false)
                        Text("Избранное").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if results.isEmpty {
                        if !query.isEmpty {
                            ContentUnavailableView.search(text: query)
                        } else if favorites {
                            ContentUnavailableView("Пока пусто", systemImage: "heart", description: Text("Нажми на сердечко в плеере."))
                        } else {
                            ContentUnavailableView {
                                Label("Медиатека пуста", systemImage: "music.note.list")
                            } actions: {
                                Button("Добавить музыку") { model.picking = true }.buttonStyle(.glass)
                            }
                        }
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(results) { t in
                                TrackRow(track: t)
                                    .contextMenu {
                                        Button(t.favorite ? "Убрать из избранного" : "В избранное", systemImage: "heart") {
                                            model.favorite(t)
                                        }
                                        Button("Название и обложка", systemImage: "photo") {
                                            model.batch = Batch(items: [Draft(track: t)], editing: true)
                                        }
                                    }
                                Divider().opacity(0.5)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 8)
            }
            .navigationTitle("Медиатека")
            .searchable(text: $query, prompt: "Трек или исполнитель")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Добавить музыку", systemImage: "plus") { model.picking = true }
                }
            }
            .background(Backdrop())
            .safeAreaInset(edge: .bottom) { MiniPlayer() }
        }
    }
}

struct Backdrop: View {
    var body: some View {
        ZStack {
            Color.ink
            RadialGradient(colors: [Color.signal.opacity(0.19), .clear], center: .topTrailing, startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

struct ImportView: View {
    @EnvironmentObject private var model: Player
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 26) {
                    VStack(spacing: 19) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 50, weight: .light)).foregroundStyle(Color.signal)
                            .symbolEffect(.pulse, options: .repeating, isActive: model.preparing)
                        Text("Добавить музыку").font(.title2.bold())
                        Text("MP3, M4A, WAV, FLAC и другие форматы, которые поддерживает устройство.")
                            .foregroundStyle(.secondary)
                        Button { model.picking = true } label: {
                            Label("Выбрать файлы", systemImage: "plus")
                                .font(.headline).frame(minHeight: 36).padding(.horizontal, 12).foregroundStyle(.black)
                        }
                        .buttonStyle(.glassProminent).tint(.white)
                    }
                    .padding(.vertical, 40).padding(.horizontal, 24)
                    .frame(maxWidth: .infinity)
                    .glassEffect(.regular, in: .rect(cornerRadius: 36))
                    Text("Можно выбрать несколько треков. MONO сохраняет их копии на устройстве.")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 12)
                }
                .multilineTextAlignment(.center).padding(20)
            }
            .background(Backdrop())
            .navigationTitle("Импорт")
            .safeAreaInset(edge: .bottom) { MiniPlayer() }
        }
    }
}

struct TrackRow: View {
    let track: Track
    @EnvironmentObject private var model: Player
    private var active: Bool { model.selected == track.id }
    var body: some View {
        Button { model.choose(track) } label: {
            HStack(spacing: 12) {
                Thumbnail(track: track)
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title).font(.headline).foregroundStyle(active ? Color.signal : Color.white)
                    Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer()
                if track.favorite {
                    Image(systemName: "heart.fill").foregroundStyle(Color.signal).font(.caption)
                }
                if active && model.playing {
                    Bars(animated: true).scaleEffect(0.73)
                } else {
                    Text(clock(track.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct Thumbnail: View {
    let track: Track
    var body: some View {
        Image(uiImage: Art.image(track, small: true))
            .resizable().scaledToFill().frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 13))
    }
}

struct MiniPlayer: View {
    @EnvironmentObject private var model: Player
    var body: some View {
        if let track = model.current {
            HStack(spacing: 4) {
                Button { model.page = .player } label: {
                    HStack(spacing: 11) {
                        Thumbnail(track: track)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.subheadline.weight(.semibold))
                            Text(track.artist).font(.caption).foregroundStyle(.secondary)
                        }.lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                Button { model.toggle() } label: {
                    Image(systemName: model.playing ? "pause.fill" : "play.fill")
                        .contentTransition(.symbolEffect(.replace)).frame(width: 39, height: 44)
                }.accessibilityLabel(model.playing ? "Пауза" : "Воспроизвести")
                Button { model.step(1) } label: {
                    Image(systemName: "forward.fill").frame(width: 39, height: 44)
                }.accessibilityLabel("Следующая песня")
            }
            .buttonStyle(.plain)
            .padding(8).padding(.trailing, 6)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
            .padding(.horizontal, 17).padding(.vertical, 5)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct QueueView: View {
    @EnvironmentObject private var model: Player
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading) {
                    if let current = model.current { TrackRow(track: current) }
                    Divider()
                    Text("Далее").font(.headline).foregroundStyle(.secondary).padding(.top)
                    if model.upcoming.isEmpty { Text("Это последний трек.").foregroundStyle(.secondary) }
                    ForEach(model.upcoming) { track in TrackRow(track: track) }
                }.padding(.horizontal, 22)
            }
            .navigationTitle("Очередь")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Закрыть", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }
}

struct TrackEditor: View {
    @EnvironmentObject private var model: Player
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var drafts: [Draft]
    @State private var index = 0
    @State private var picker: PhotosPickerItem?
    @State private var loading = false
    @State private var saving = false
    @State private var message: String?
    @FocusState private var focus: Field?
    private enum Field { case title, artist }
    let editing: Bool
    let skipped: Int

    init(batch: Batch) {
        _drafts = State(initialValue: batch.items)
        editing = batch.editing
        skipped = batch.skipped
    }

    private var locked: Bool { loading || saving }
    private var draft: Draft { drafts[index] }
    private var photo: UIImage {
        if let jpeg = draft.jpeg, let image = UIImage(data: jpeg) { return image }
        if draft.removeCover { return UIImage(named: "Horizon\(draft.track.background)") ?? UIImage() }
        return Art.image(draft.track)
    }
    private var caption: String {
        if saving { return "Сохранение…" }
        if editing { return "Сохранить" }
        return drafts.count == 1 ? "Добавить в медиатеку" : "Добавить все (\(drafts.count))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if drafts.count > 1 { paging }
                    photoPicker
                    Text(draft.track.original).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    fields
                    if skipped > 0 {
                        Text("Пропущено файлов: \(skipped). Они уже есть в медиатеке или не открываются.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let message { Text(message).font(.footnote).foregroundStyle(.orange) }
                    Button(action: save) {
                        Text(caption).font(.headline).foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 42)
                    }
                    .buttonStyle(.glassProminent).tint(.white).disabled(locked)
                }
                .padding(.horizontal, 24).padding(.vertical, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Backdrop())
            .navigationTitle(editing ? "Оформление трека" : drafts.count > 1 ? "Новые треки" : "Новый трек")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена", systemImage: "xmark") {
                        Disk.discard(drafts)
                        model.batch = nil
                    }.disabled(saving)
                }
            }
        }
    }

    private var paging: some View {
        HStack(spacing: 17) {
            Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 23, height: 30) }
                .disabled(index == 0).accessibilityLabel("Предыдущий")
            Text("Трек \(index + 1) из \(drafts.count)").monospacedDigit().contentTransition(.numericText())
            Button { move(1) } label: { Image(systemName: "chevron.right").frame(width: 23, height: 30) }
                .disabled(index == drafts.count - 1).accessibilityLabel("Следующий")
        }
        .buttonStyle(.glass).tint(.white).disabled(locked)
    }

    private var photoPicker: some View {
        VStack(spacing: 10) {
            PhotosPicker(selection: $picker, matching: .images) {
                VStack(spacing: 12) {
                    Image(uiImage: photo).resizable().scaledToFit()
                        .frame(maxWidth: 310, maxHeight: 236)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "photo").frame(width: 43, height: 43)
                                .glassEffect(.regular.interactive(), in: Circle()).padding(10)
                        }
                        .shadow(radius: 13, y: 7)
                        .id(draft.id).transition(.scale(scale: 0.88).combined(with: .opacity))
                    Text(loading ? "Обработка…" : "Выбрать обложку").font(.subheadline.weight(.medium))
                }
            }
            .buttonStyle(.plain).disabled(locked)
            .onChange(of: picker) { _, pick in
                guard let pick else { return }
                loading = true
                let target = index
                Task {
                    defer { picker = nil; loading = false }
                    do {
                        guard let raw = try await pick.loadTransferable(type: Data.self) else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        let jpeg = await Task.detached(priority: .userInitiated) { Disk.coverJPEG(raw) }.value
                        guard let jpeg else { throw CocoaError(.fileReadCorruptFile) }
                        drafts[target].jpeg = jpeg
                        drafts[target].removeCover = false
                        message = nil
                    } catch { message = "Не удалось открыть фото. Попробуй другое изображение." }
                }
            }
            if draft.jpeg != nil || (draft.track.cover != nil && !draft.removeCover) {
                Button("Сбросить обложку") {
                    drafts[index].jpeg = nil
                    drafts[index].removeCover = true
                }
                .font(.footnote).disabled(locked)
            }
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Название").font(.subheadline).foregroundStyle(.secondary)
            TextField("Название трека", text: $drafts[index].track.title)
                .focused($focus, equals: .title).submitLabel(.next).onSubmit { focus = .artist }
                .padding(15).background(.white.opacity(0.07), in: .rect(cornerRadius: 17))
            Text("Исполнитель").font(.subheadline).foregroundStyle(.secondary)
            TextField("Мои файлы", text: $drafts[index].track.artist)
                .focused($focus, equals: .artist).submitLabel(.done).onSubmit { focus = nil }
                .padding(15).background(.white.opacity(0.07), in: .rect(cornerRadius: 17))
        }
        .disabled(saving)
    }

    private func move(_ step: Int) {
        focus = nil
        message = nil
        withAnimation(reduce ? nil : .spring(duration: 0.48)) {
            index = min(drafts.count - 1, max(0, index + step))
        }
    }

    private func save() {
        guard !locked else { return }
        if let empty = drafts.firstIndex(where: { $0.track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            index = empty
            focus = .title
            message = "Введи название трека."
            return
        }
        focus = nil
        saving = true
        Task {
            do { try await model.commit(drafts, editing: editing) }
            catch { saving = false; message = "Не удалось сохранить. Проверь свободное место и повтори попытку." }
        }
    }
}
