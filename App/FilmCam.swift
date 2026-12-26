import SwiftUI
import UniformTypeIdentifiers

@main
struct FilmCam: App {
    var body: some Scene {
        WindowGroup { CameraScreen().preferredColorScheme(.dark) }
    }
}

struct CameraScreen: View {
    @StateObject private var camera = Camera()
    @Environment(\.scenePhase) private var phase
    @AppStorage("stock") private var last = "P400"
    @AppStorage("saveSource") private var keep = false
    @State private var look = Look(Film.stock[0])
    @State private var catalog = Film.stock
    @State private var movie = false
    @State private var locked = false
    @State private var zoom: CGFloat = 1
    @State private var ev: Float = 0
    @State private var tuning = false
    @GestureState private var compare = false
    private let amber = Color(red: 1, green: 0.76, blue: 0.34)

    var body: some View {
        VStack(spacing: 9) {
            header
            ZStack {
                Color.black
                Viewfinder(finder: camera.finder)
                if !camera.ready {
                    if camera.denied {
                        Button("打开系统设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    } else {
                        Button("重新启动相机") { camera.activate(true) }
                    }
                }
                if compare { Text("原图").padding(8).background(.black.opacity(0.6), in: Capsule()) }
            }
            .aspectRatio(movie ? 9.0/16.0 : 3.0/4.0, contentMode: .fit)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.18, maximumDistance: 60)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .updating($compare) { value, state, _ in
                    if case .second(true, _) = value { state = true }
                })
            .onChange(of: compare) { _, on in
                var live = look
                if on { live.amount = 0 }
                camera.finder.set(live)
            }
            Text(camera.status).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            focalStrip.disabled(camera.busy)
            filmStrip.disabled(camera.busy)
            bottom
        }
        .padding(.vertical, 6)
        .background(Color(white: 0.055).ignoresSafeArea())
        .tint(amber)
        .onAppear {
            let url = Storage.documents.appendingPathComponent("my-films.json")
            if let bytes = try? Data(contentsOf: url), let saved = try? Film.decode(bytes) {
                catalog = saved.map { item in
                    var f = item
                    if f.amount == nil { f.grain = 0 }
                    return f
                }
            }
            choose(catalog.first { $0.id == last } ?? catalog[0])
            if phase == .active { camera.activate(true) }
        }
        .onChange(of: phase) { _, state in
            if state == .active && !camera.ready { camera.activate(true) }
            if state == .background { camera.activate(false) }
        }
        .onChange(of: camera.ready) { _, ok in if ok { adjust() } }
        .onChange(of: camera.busy) { _, busy in if !busy { adjust() } }
        .sheet(isPresented: $tuning) {
            Tuning(look: $look, catalog: $catalog, keep: $keep, report: camera.report,
                   apply: { camera.finder.set(look) }, choose: choose)
                .presentationDetents([.fraction(0.43), .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func choose(_ f: Film) {
        last = f.id
        let next = Look(f)
        look = next
        camera.finder.set(next)
    }

    private func adjust() { camera.adjust(ev: ev, zoom: zoom, whiteLock: locked) }

    private var header: some View {
        HStack {
            Text("拾光  /  35").font(.headline.monospaced())
            Spacer()
            if camera.recording {
                Text(camera.didStart, style: .timer).monospacedDigit().foregroundStyle(.red)
            } else {
                Button(locked ? "WB 锁定" : "AWB") { locked.toggle(); adjust() }
                    .font(.caption.monospaced()).disabled(camera.busy)
                Button { tuning = true } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 44, height: 40)
                }.disabled(camera.busy).accessibilityLabel("调色和设备信息")
            }
        }.padding(.horizontal)
    }

    private var focalStrip: some View {
        HStack(spacing: 14) {
            ForEach([24, 28, 35, 48], id: \.self) { mm in
                let ratio = CGFloat(mm)/24
                Button("\(mm)") { zoom = ratio; adjust() }
                    .foregroundStyle(zoom == ratio ? amber : .white)
                    .accessibilityLabel("等效 \(mm) 毫米")
            }
            Slider(value: $ev, in: -2...2, step: 0.1).accessibilityLabel("曝光补偿")
                .onChange(of: ev) { _, _ in adjust() }
            Text(String(format: "%+.1f", ev)).frame(width: 38)
        }.font(.subheadline.monospaced()).padding(.horizontal)
    }

    private var filmStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(catalog) { f in
                    let selected = f.id == look.film.id
                    Button { choose(f) } label: {
                        VStack(spacing: 3) {
                            Text(f.id).font(.subheadline.monospaced().bold())
                            Text(f.title).font(.caption)
                        }.padding(.vertical, 7).frame(minWidth: 62)
                            .background(selected ? amber : Color(white: 0.14), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(selected ? .black : .white)
                    }
                }
            }.padding(.horizontal)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private var bottom: some View {
        HStack {
            Button("照片") { movie = false }.disabled(camera.busy)
                .foregroundStyle(movie ? .secondary : .primary).frame(maxWidth: .infinity)
            Button {
                if camera.recording { camera.stop() }
                else { camera.snap(movie: movie, look: look, keep: keep) }
            } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 3).frame(width: 74, height: 74)
                    if camera.recording {
                        RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 32, height: 32)
                    } else if camera.busy {
                        ProgressView()
                    } else {
                        Circle().fill(movie ? Color.red : Color.white).frame(width: 61, height: 61)
                    }
                }
            }.disabled(!camera.recording && (!camera.ready || camera.busy))
                .accessibilityLabel(camera.recording ? "停止录像" : (movie ? "录制短片" : "拍照"))
            Button("短片 30s") { movie = true }.disabled(camera.busy)
                .foregroundStyle(movie ? .primary : .secondary).frame(maxWidth: .infinity)
        }.font(.subheadline.bold())
    }
}

struct Tuning: View {
    @Binding var look: Look
    @Binding var catalog: [Film]
    @Binding var keep: Bool
    let report: String
    let apply: () -> Void
    let choose: (Film) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var notice = ""
    @State private var replacement: [Film] = []
    @State private var confirmReplace = false

    private func row(_ name: String, _ value: Binding<Float>) -> some View {
        HStack {
            Text(name)
            Slider(value: value, in: 0...1).accessibilityLabel(name)
            Text("\(Int((value.wrappedValue*100).rounded()))").monospacedDigit().frame(width: 34)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row("浓度", $look.amount)
                    row("颗粒", $look.grain)
                    row("红晕", $look.halo)
                    row("泛光", $look.bloom)
                }
                Section("配方") {
                    Button("保存本卷参数") {
                        let edited = look.recipe
                        persist(catalog.map { $0.id == edited.id ? edited : $0 }, id: edited.id)
                    }
                    Button("从电脑导入配方 · JSON") { importing = true }
                    Button("恢复内置配方") {
                        replacement = Film.stock
                        confirmReplace = true
                    }
                    if !notice.isEmpty { Text(notice).font(.footnote) }
                    Text("电脑导出的单卷会添加到最前面。整套导入前可在「文件」备份 my-films.json。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("拍摄") {
                    Toggle("同时保存原片", isOn: $keep)
                    Text("竖屏主摄 · 24–48 mm 为等效裁切。短片开始时切到 1080p，构图以录制中为准。")
                        .font(.caption)
                }
                Section("设备检测") {
                    Text(report).font(.caption.monospaced()).textSelection(.enabled)
                    ShareLink(item: report) { Label("分享检测结果", systemImage: "square.and.arrow.up") }
                }
            }
            .navigationTitle(look.film.id + " · " + look.film.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .alert("替换现有配方库？", isPresented: $confirmReplace) {
                Button("取消", role: .cancel) { replacement = [] }
                Button("替换", role: .destructive) {
                    if let first = replacement.first { persist(replacement, id: first.id) }
                    replacement = []
                }
            } message: {
                Text("现有配方将被替换为 \(replacement.count) 款配方。")
            }
            .onChange(of: [look.amount, look.grain, look.halo, look.bloom]) { _, _ in apply() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= Film.maxBytes else { throw CocoaError(.fileReadTooLarge) }
                    let films = try Film.decode(Data(contentsOf: url))
                    if films.count == 1, var added = films.first, added.cube16 != nil {
                        if let same = catalog.first(where: { $0 == added }) {
                            choose(same)
                            notice = "已选中已有配方"
                            return
                        }
                        if catalog.contains(where: { $0.id == added.id }) {
                            added.id = "L" + String(UUID().uuidString.prefix(5))
                        }
                        persist([added] + catalog, id: added.id)
                    } else {
                        replacement = films
                        confirmReplace = true
                    }
                } catch { notice = "导入失败，原配方未变。" + error.localizedDescription }
            }
        }
    }

    private func persist(_ films: [Film], id: String) {
        do {
            guard films.count <= 40 else { notice = "配方库已满，最多 40 款"; return }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            let data = try encoder.encode(films)
            guard data.count <= Film.maxBytes else { notice = "配方库超过 8 MB，未写入"; return }
            try data.write(to: Storage.documents.appendingPathComponent("my-films.json"), options: .atomic)
            catalog = films
            choose(films.first { $0.id == id } ?? films[0])
            notice = "已保存 \(films.count) 款配方"
        } catch { notice = error.localizedDescription }
    }
}
