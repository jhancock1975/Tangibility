import SwiftUI
import TangibilityModel

/// The few controls that stay on the glass in room mode; the rest of the screen is the window.
struct RoomOverlay: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 10) {
            top
            if !model.tour.isActive { actions }
            if let m = model.roomStatus.message { message(m) }
            if model.glasses.isConnected {
                Label("On your glasses. Turn the phone to look around.", systemImage: "eyeglasses")
                    .font(.callout).multilineTextAlignment(.center).padding(14)
                    .glassEffect(.regular, in: .rect(cornerRadius: 18)).accessibilityIdentifier("roomGlasses")
            }
            Spacer(minLength: 0)
            RoomCaption(model: model)
            if let i = model.roomFocus?.stop, model.spots.indices.contains(i), ["Chances", "The pick"].contains(model.spots[i]) { DaringSlider(model: model) }
            if model.tour.isActive { TourControls(tour: model.tour) } else { stops }
            HStack(alignment: .bottom) {
                MoveStick { x, y in model.roomRenderer?.room?.drive.x = x; model.roomRenderer?.room?.drive.y = y }
                Spacer()
                HoldButton(symbol: "arrow.turn.up.left", label: "Turn left", hold: { turn($0 ? -1 : 0) }) { model.roomRenderer?.turn(by: -45) }
                    .accessibilityIdentifier("roomTurnLeft")
                HoldButton(symbol: "arrow.turn.up.right", label: "Turn right", hold: { turn($0 ? 1 : 0) }) { model.roomRenderer?.turn(by: 45) }
                    .accessibilityIdentifier("roomTurnRight")
            }
        }
        .overlay {   // what the caption is about
            if !model.glasses.isConnected {
                Circle().fill(.white).frame(width: 7, height: 7).shadow(radius: 2).opacity(0.8)
                    .allowsHitTesting(false).accessibilityHidden(true).ignoresSafeArea()
            }
        }
        .buttonStyle(.glass)
        .padding(.horizontal, 14).padding(.bottom, 4)
    }

    private var top: some View {
        HStack(spacing: 8) {
            Button { model.exitRoom() } label: { Label("Edit", systemImage: "slider.horizontal.3") }
                .accessibilityHint("Leaves the room for the editor").accessibilityIdentifier("roomExit")
            Spacer()
            if let loss = model.status?.loss {
                Text(model.isGenerating ? "Writing" : "Round \(model.status?.step ?? 0) · error \(loss.lossText)")
                    .font(.caption2.monospacedDigit()).lineLimit(1).padding(.horizontal, 12).padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule).accessibilityIdentifier("roomLoss")
            }
            Spacer()
            PositionMenu(model: model)
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button { model.tour.start() } label: { Label("Tour", systemImage: "headphones") }
                .accessibilityLabel("Guided tour").accessibilityIdentifier("roomTour")
            Button { model.isTraining ? model.pause() : model.startTraining() } label: {
                Label(model.isTraining ? "Pause" : "Learn", systemImage: model.isTraining ? "pause.fill" : "graduationcap.fill")
            }
            .disabled(model.isGenerating).accessibilityIdentifier("roomTrain")
            Button { model.isGenerating ? model.stopGenerating() : model.generate() } label: {
                Label(model.isGenerating ? "Stop" : "Write", systemImage: model.isGenerating ? "stop.fill" : "pencil.line")
            }
            .accessibilityIdentifier("roomWrite")
        }
    }

    private func message(_ m: String) -> some View {
        VStack(spacing: 8) {
            Text(m).font(.callout).multilineTextAlignment(.center).accessibilityIdentifier("roomMessage")
            if model.roomStatus == .cameraDenied, let u = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(u) }
            }
        }
        .padding(14).glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private var stops: some View {
        HStack(spacing: 8) {
            if let i = model.roomFocus?.stop {
                if i > 0 {
                    Button { go(i - 1) } label: { Label("Back", systemImage: "chevron.left") }
                        .accessibilityIdentifier("roomBack")
                }
                if i + 1 < model.spots.count {
                    Button { go(i + 1) } label: {
                        HStack { Text("Next: \(model.spots[i + 1])").lineLimit(1).minimumScaleFactor(0.7); Image(systemName: "chevron.right") }
                    }
                    .buttonStyle(.glassProminent).accessibilityIdentifier("roomNext")
                }
            }
        }
        .font(.headline).controlSize(.large)
    }

    private func go(_ i: Int) { model.roomRenderer?.stand(at: model.spots[i]) }
    private func turn(_ d: Float) { model.roomRenderer?.room?.drive.z = d }
}

/// A view of its own: rebuilt with the round counter it would drop taps while open.
private struct PositionMenu: View {
    let model: AppModel
    var body: some View {
        Menu {
            Button("Back to the start", systemImage: "backward.end") { model.tour.stop(); model.roomRenderer?.restartRoom() }
                .accessibilityIdentifier("roomRestart")
            Button("Straighten the hall", systemImage: "scope") { model.roomRenderer?.recenterRoom() }
                .accessibilityIdentifier("roomRecenter")
            Menu("Go to…", systemImage: "figure.walk") {
                ForEach(model.spots, id: \.self) { s in Button(s) { model.tour.stop(); model.roomRenderer?.stand(at: s) } }
            }
        } label: { Label("Reset", systemImage: "scope") }
            .accessibilityIdentifier("roomPosition")
    }
}

/// Temperature, where its effect is on the walls.
private struct DaringSlider: View {
    @Bindable var model: AppModel
    var body: some View {
        HStack(spacing: 10) {
            Text("Safe")
            Slider(value: $model.temperature, in: 0.1...1.5)
                .accessibilityLabel("Daring").accessibilityHint("How often it picks unlikely characters. Also called temperature.")
                .accessibilityIdentifier("roomDaring")
            Text("Daring")
        }
        .font(.subheadline.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }
}

private struct TourControls: View {
    @Bindable var tour: HallTour
    var body: some View {
        HStack(spacing: 8) {
            Button { tour.go(-1) } label: { Image(systemName: "backward.end.fill") }
                .disabled(tour.index == 0).accessibilityLabel("Previous").accessibilityIdentifier("tourBack")
            Button { tour.togglePause() } label: { Image(systemName: tour.isPaused ? "play.fill" : "pause.fill") }
                .accessibilityLabel(tour.isPaused ? "Resume tour" : "Pause tour").accessibilityIdentifier("tourPause")
            Button { tour.go(1) } label: { Image(systemName: "forward.end.fill") }
                .accessibilityLabel("Next").accessibilityIdentifier("tourNext")
            Toggle(isOn: $tour.muted) { Image(systemName: tour.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") }
                .toggleStyle(.button).accessibilityLabel("Mute narration").accessibilityIdentifier("tourMute")
            Spacer()
            Button { tour.stop() } label: { Text("End tour").lineLimit(1).fixedSize() }.accessibilityIdentifier("tourStop")
        }
        .controlSize(.large)
    }
}

/// Drag to walk: up is the way you're facing. Letting go stops you.
private struct MoveStick: View {
    let move: (Float, Float) -> Void
    @GestureState private var drag = CGSize.zero
    private let reach: CGFloat = 34

    private var knob: CGSize {
        let n = hypot(drag.width, drag.height)
        return n > reach ? CGSize(width: drag.width / n * reach, height: drag.height / n * reach) : drag
    }

    var body: some View {
        ZStack {
            VStack { Image(systemName: "chevron.up"); Spacer(); Image(systemName: "chevron.down") }.padding(7)
            HStack { Image(systemName: "chevron.left"); Spacer(); Image(systemName: "chevron.right") }.padding(7)
            Image(systemName: "figure.walk").font(.title3).frame(width: 46, height: 46)
                .background(.white.opacity(0.9), in: .circle).foregroundStyle(.black).offset(knob)
        }
        .font(.caption2.weight(.bold))
        .frame(width: 104, height: 104)
        .glassEffect(.regular, in: .circle)
        .contentShape(.circle)
        .gesture(DragGesture(minimumDistance: 0).updating($drag) { v, s, _ in s = v.translation })
        .onChange(of: drag) { move(Float(knob.width / reach), Float(-knob.height / reach)) }   // also runs when the drag is cut short
        .onDisappear { move(0, 0) }
        .accessibilityElement().accessibilityLabel("Walk").accessibilityHint("Drag the way you want to go")
        .accessibilityIdentifier("roomStick")
    }
}

/// Acts for as long as it is held. VoiceOver gets a single step instead.
private struct HoldButton: View {
    let symbol: String, label: String
    let hold: (Bool) -> Void
    let step: () -> Void
    @GestureState private var down = false
    var body: some View {
        Image(systemName: symbol).font(.title3.weight(.semibold)).frame(width: 60, height: 60)
            .glassEffect(.regular.tint(down ? .white.opacity(0.4) : .clear), in: .circle)
            .contentShape(.circle)
            .gesture(DragGesture(minimumDistance: 0).updating($down) { _, s, _ in s = true })
            .onChange(of: down) { hold(down) }
            .onDisappear { hold(false) }
            .accessibilityElement().accessibilityLabel(label).accessibilityAddTraits(.isButton).accessibilityAction { step() }
    }
}

/// The words on the glass: the tour's while it runs, else whatever the person is looking at.
struct RoomCaption: View {
    let model: AppModel
    /// Glasses look like a big screen some way off, so they need bigger words.
    var large = false

    var body: some View {
        if let s = model.tour.step {
            card("Tour · \(model.tour.index + 1) of \(model.tour.steps.count)", s.say, id: "\(model.tour.index)", hint: model.turnHint)
        } else if let f = model.roomFocus {
            let stop = model.spots.indices.contains(f.stop) ? model.spots[f.stop] : ""
            card(f.panel?.title ?? stop, f.panel?.body ?? Self.lookAround(stop), id: f.panel?.id ?? "", hint: nil)
        }
    }

    private func card(_ title: String, _ text: String, id: String, hint: TurnHint?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(large ? .system(size: 32, weight: .bold) : .headline).accessibilityIdentifier("roomCaptionTitle")
                Spacer()
                if let hint, let t = hint.text {
                    Label(t, systemImage: hint.symbol).font(large ? .system(size: 28, weight: .bold) : .subheadline.weight(.bold)).padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Theme.gold, in: .capsule).foregroundStyle(.black).accessibilityIdentifier("roomHint")
                }
            }
            Text(text).font(large ? .system(size: 27) : .subheadline).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("roomCaption")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.black.opacity(0.62), in: .rect(cornerRadius: 20))
        .foregroundStyle(.white)
        .animation(.easeInOut(duration: 0.2), value: id)
    }

    /// Shown when the person is looking down the hall rather than at something.
    static func lookAround(_ stop: String) -> String {
        if stop == "Input" { return "You're standing where text enters the model. Turn around to see what it's reading. Watch the letters leave the wall, then tap Next to follow them." }
        if stop == "Look-up table" { return "Each letter flies in, finds its own row on these walls and lights it up. Point the dot at a wall to see why." }
        if stop == "Text as numbers" { return "Each letter lands here as a column of numbers. The left wall is which letter; the right wall is where it sits." }
        if stop == "Scores" { return "The way out. Every character the model knows has a row on these walls, with its score for coming next. Point the dot at a wall." }
        if stop == "Chances" { return "The same rows, now as chances. Follow the lines from the likeliest ones to the end wall." }
        if stop == "The pick" { return "Out comes a character. Tap Write to see it add letters one at a time." }
        if stop.hasSuffix("attention") { return "Here each letter looks back at earlier ones for clues. Point the dot at a square, or at one of the letters under it." }
        return "Here the model thinks about what it just gathered. Point the dot at the dots on either wall."
    }
}
