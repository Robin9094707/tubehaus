import AVKit
import SwiftUI

@MainActor
struct WatchPage: View {
    @ObservedObject var model: TubeModel
    let state: TubeState
    let video: TubeCard
    let options: () -> Void
    @State private var descriptionOpen = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PlayerPanel(model: model, transport: model.transport, state: state, video: video, fullscreen: false)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 7) {
                    Text(video.title.isEmpty ? model.text("Video") : video.title)
                        .font(.title2.bold())
                        .textSelection(.enabled)
                    if !video.subtitle.isEmpty {
                        Button {
                            let channel = TubeCard(id: video.authorId, title: video.subtitle, kind: "channel", subtitle: "",
                                                   image: "", authorId: "", short: false)
                            model.open(channel)
                        } label: {
                            Label(video.subtitle, systemImage: "person.crop.circle")
                                .font(.subheadline.weight(.medium))
                        }
                        .disabled(video.authorId.isEmpty)
                    }
                }

                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        Button { model.player("like") } label: {
                            Label(model.text(state.liked ? "Liked" : "Like"), systemImage: state.liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        }
                        Button { model.player("save") } label: {
                            Label(model.text("Watch later"), systemImage: state.saved ? "bookmark.fill" : "bookmark")
                        }
                        Button { model.player("download") } label: { Label(model.text("Download"), systemImage: "arrow.down.circle") }
                        if let url = video.youtubeURL { ShareLink(item: url) }
                        Button(action: options) {
                            Label(model.text("More"), systemImage: "ellipsis.circle")
                        }
                    }
                    .buttonStyle(.glass)
                    .padding(.horizontal, 2)
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)

                if !state.description.isEmpty {
                    DisclosureGroup(model.text("Description"), isExpanded: $descriptionOpen) {
                        Text(state.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 10)
                    }
                }

                if !state.hideRelated && !state.related.isEmpty {
                    Divider()
                    Text(model.text("Up next")).font(.title3.bold())
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(uniqueRelated, id: \.identity) { related in
                            Button { model.open(related) } label: {
                                HStack(spacing: 13) {
                                    if !state.hideThumbs {
                                        TubeArtwork(card: related)
                                            .frame(width: 120, height: 68)
                                            .clipShape(.rect(cornerRadius: 10))
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(related.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                        if !related.subtitle.isEmpty {
                                            Text(related.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .multilineTextAlignment(.leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: 1000)
            .padding(.horizontal, 15)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width > proxy.size.height
        } action: { landscape in
            if landscape, state.rotateFull, UIDevice.current.userInterfaceIdiom == .phone,
               !state.fullscreen, !UIDevice.current.orientation.isPortrait {
                model.player("fullscreen")
            }
        }
    }

    private var uniqueRelated: [TubeCard] {
        var keys = Set<String>()
        return state.related.filter { keys.insert($0.identity).inserted }
    }
}

@MainActor
struct PlayerPanel: View {
    let model: TubeModel
    @ObservedObject var transport: TransportModel
    let state: TubeState
    let video: TubeCard
    let fullscreen: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.openURL) private var openURL
    @State private var showingControls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var progress: Double?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                KotlinView { model.core.playerView() }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                if let error = state.error {
                    VStack(spacing: 12) {
                        Text(error).font(.subheadline).multilineTextAlignment(.center).lineLimit(4)
                        if state.errorAge, let url = video.youtubeURL {
                            Button(model.text("Watch on YouTube")) { openURL(url) }.buttonStyle(.glassProminent)
                        } else {
                            Button(model.text("Retry")) { model.player("retry") }.buttonStyle(.glassProminent)
                        }
                    }
                    .padding(20)
                    if fullscreen {
                        VStack {
                            HStack {
                                glassButton("arrow.down.right.and.arrow.up.left", "Exit full screen") { model.player("fullscreen") }
                                Spacer()
                            }
                            Spacer()
                        }.padding(24)
                    }
                } else {
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.18)) { showingControls.toggle() }
                            scheduleHide()
                        }
                        .onTapGesture(count: 2, coordinateSpace: .local) { location in
                            model.player("skip", location.x < geometry.size.width / 2 ? -10_000 : 10_000)
                            reveal()
                        }
                        .accessibilityHidden(true)

                    if showingControls || voiceOver {
                        controls
                    } else if state.loading || transport.value.buffering {
                        ProgressView().allowsHitTesting(false)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear { scheduleHide() }
        .onDisappear { hideTask?.cancel() }
        .onChange(of: transport.value.playing) { _, playing in
            if playing { scheduleHide() } else { reveal() }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { landscape in
            if fullscreen && !landscape && state.rotateFull && UIDevice.current.userInterfaceIdiom == .phone
                && UIDevice.current.orientation.isPortrait {
                model.player("fullscreen")
            }
        }
    }

    private var controls: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.52), .clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            GlassEffectContainer(spacing: 21) {
                HStack(spacing: 20) {
                    glassButton("gobackward.10", "Back 10 seconds") { model.player("skip", -10_000); reveal() }
                    if state.loading || transport.value.buffering {
                        ProgressView().frame(width: 50, height: 50)
                    } else {
                        glassButton(transport.value.playing ? "pause.fill" : "play.fill",
                                    transport.value.playing ? "Pause" : "Play", size: 50) { model.player("play"); reveal() }
                    }
                    glassButton("goforward.10", "Forward 10 seconds") { model.player("skip", 10_000); reveal() }
                }
            }
            VStack {
                HStack(spacing: 8) {
                    if fullscreen {
                        glassButton("arrow.down.right.and.arrow.up.left", "Exit full screen") { model.player("fullscreen") }
                    }
                    Spacer(minLength: 0)
                    if state.hasCaptions {
                        glassButton(state.captions ? "captions.bubble.fill" : "captions.bubble", "Captions") {
                            model.player("captions"); reveal()
                        }
                    }
                    Menu {
                        Section(model.text("Quality")) {
                            Button(model.text("Auto")) { model.player("quality") }
                            ForEach(state.qualities, id: \.self) { height in
                                Button {
                                    model.player("quality", height)
                                } label: {
                                    if height == state.quality { Label("\(height)p", systemImage: "checkmark") } else { Text("\(height)p") }
                                }
                            }
                        }
                        Menu(model.text("Playback speed")) {
                            ForEach([50, 75, 100, 125, 150, 175, 200], id: \.self) { speed in
                                Button("\(Double(speed) / 100)×") { model.player("speed", speed) }
                            }
                        }
                        if state.canPip { Button(model.text("Picture in Picture")) { model.player("pip") } }
                        Button(model.text("Next")) { model.player("next") }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 42, height: 42)
                            .glassEffect(.regular.interactive())
                    }
                    .accessibilityLabel(model.text("Playback settings"))
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    Text(timestamp(Int64(progress ?? Double(transport.value.position))))
                        .font(.caption.monospacedDigit())
                        .accessibilityHidden(true)
                    Slider(value: Binding(
                        get: { min(progress ?? Double(transport.value.position), duration) },
                        set: { progress = $0 }
                    ), in: 0...duration) { editing in
                        if editing {
                            hideTask?.cancel()
                        } else if let target = progress {
                            model.player("seek", Int(target))
                            progress = nil
                            reveal()
                        }
                    }
                    .tint(.white)
                    .disabled(transport.value.duration == 0)
                    .accessibilityLabel(model.text("Position"))
                    AudioRoutePicker().frame(width: 32, height: 30)
                        .accessibilityLabel("AirPlay")
                    if !fullscreen {
                        glassButton("arrow.up.left.and.arrow.down.right", "Full screen") { model.player("fullscreen") }
                    }
                }
            }
            .padding(.horizontal, fullscreen ? 32 : 11)
            .padding(.vertical, fullscreen ? 23 : 7)
        }
    }

    private var duration: Double { Double(max(1, transport.value.duration)) }

    private func glassButton(_ icon: String, _ title: String, size: CGFloat = 42, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size > 42 ? 22 : 16, weight: .semibold))
                .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive())
        .accessibilityLabel(model.text(title))
    }

    private func timestamp(_ milliseconds: Int64) -> String {
        let seconds = max(0, milliseconds / 1000)
        return String(format: "%lld:%02lld", seconds / 60, seconds % 60)
    }

    private func reveal() {
        withAnimation(.easeInOut(duration: 0.18)) { showingControls = true }
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard showingControls, !voiceOver, transport.value.playing, progress == nil else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.18)) { showingControls = false }
        }
    }
}

private struct AudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .white
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

@MainActor
struct MiniPlayback: View {
    let model: TubeModel
    @ObservedObject var transport: TransportModel
    let video: TubeCard

    var body: some View {
        HStack(spacing: 12) {
            Button { model.player("resume") } label: {
                HStack(spacing: 10) {
                    TubeArtwork(card: video)
                        .frame(width: 53, height: 35)
                        .clipShape(.rect(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.title.isEmpty ? model.text("Video") : video.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if !video.subtitle.isEmpty {
                            Text(video.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { model.player("play") } label: {
                Image(systemName: transport.value.playing ? "pause.fill" : "play.fill")
                    .frame(width: 36, height: 41)
            }.buttonStyle(.plain)
             .accessibilityLabel(model.text(transport.value.playing ? "Pause" : "Play"))
            Button { model.player("close") } label: {
                Image(systemName: "xmark").frame(width: 34, height: 41)
            }.buttonStyle(.plain)
             .accessibilityLabel(model.text("Close"))
        }
        .padding(7)
        .glassEffect(.regular, in: .capsule)
    }
}
