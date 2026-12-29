import SwiftUI

/// This iPhone shows the court while another one is the racket.
struct ScreenViewerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var client = ScreenClient()
    @State private var chosen: ScreenClient.Racket?
    @State private var code = ""
    @State private var viewpoint: Viewpoint = .player

    var body: some View {
        NavigationStack {
            Group {
                switch client.state {
                case .searching, .wrongCode:
                    RacketSearch(client: client, chosen: $chosen, code: $code,
                                 instruction: "On the racket iPhone, open Train, tap Screen and turn it on.")
                case .connecting: ProgressView("Connecting…")
                case .connected, .lost: court
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Court Screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            client.search()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            client.stop()
        }
    }

    private var court: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                CourtSceneView(geometry: client.receiver.setup?.geometry ?? RacketGeometry(),
                               viewpoint: client.status?.lesson?.lesson == .shadow || client.status?.closeUp == true ? .coach : viewpoint) { _ in client.courtFrame() }
                if client.status?.rally != nil {
                    // The second player's side of the net.
                    CourtSceneView(geometry: client.receiver.setup?.geometry ?? RacketGeometry(), viewpoint: viewpoint) { _ in
                        client.courtFrame().turned
                    }
                }
            }
            .overlay(alignment: .topTrailing) { originNote.padding(10) }
            .overlay(alignment: .top) { result.padding(.top, 48) }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            if client.state == .lost {
                NoticeBanner(text: "Waiting for the racket. Open Train on the racket iPhone.")
            } else if let status = client.status {
                if status.beats != nil { BeatDots(on: client.beatsOn) }
                HStack {
                    Text(status.hint).foregroundStyle(Theme.text)
                    Spacer()
                    Text(status.rally.map { "\($0.score.host) : \($0.score.guest)" } ?? status.lesson.map { "\($0.count)/\($0.needed)" } ?? "\(status.ballsIn)/\(status.balls) in").monospacedDigit().foregroundStyle(Theme.accent)
                }
                .font(.headline)
            }
            Picker("Viewpoint", selection: $viewpoint) {
                ForEach(Viewpoint.choices) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var originNote: some View {
        HStack(spacing: 4) {
            OriginBadge(origin: .estimated)
            OriginBadge(origin: .simulated)
        }
    }

    private func reach(_ shot: ScreenShot) -> String {
        if let peak = shot.peak, peak >= ScreenShot.highFrom { return String(format: " · %.0f m high", peak) }
        return shot.distance.map { String(format: " · %.1f m", $0) } ?? ""
    }

    @ViewBuilder private var result: some View {
        if let count = client.status?.countdown {
            Text("\(count)").font(.system(size: 96, weight: .bold)).monospacedDigit().foregroundStyle(Theme.accent)
        } else if client.status?.rally != nil {
            EmptyView()
        } else if let shot = client.decidedShot {
            VStack(spacing: 4) {
                Text(shot.title.uppercased()).font(.system(size: 52, weight: .heavy)).foregroundStyle(shot.outcome.color)
                Text("\(Int(shot.speed.rounded())) km/h" + reach(shot)
                     + (shot.assisted ? " · with assist" : ""))
                    .font(.headline).monospacedDigit().foregroundStyle(Theme.text)
            }
        } else if client.status?.missed == true {
            Text("No swing").font(.largeTitle.weight(.bold)).foregroundStyle(Theme.warning)
        }
    }
}

/// Lights up with the beeps. The last, gold one is the hit.
struct BeatDots: View {
    let on: [Bool]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Array(on.enumerated()), id: \.offset) { index, isOn in
                let isHit = index == on.count - 1
                Circle()
                    .fill(isOn ? (isHit ? Theme.accent : Theme.text) : Theme.secondarySurface)
                    .frame(width: isHit ? 26 : 18, height: isHit ? 26 : 18)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Finds the first racket nearby and asks for its code.
struct RacketSearch: View {
    let client: ScreenClient
    @Binding var chosen: ScreenClient.Racket?
    @Binding var code: String
    let instruction: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(instruction).foregroundStyle(Theme.secondaryText)
            if let error = client.searchError { NoticeBanner(text: error, color: Theme.error) }
            if client.state == .wrongCode { NoticeBanner(text: "That code didn't work. Check it on the racket iPhone.", color: Theme.error) }
            if client.state == .connecting || client.state == .lost {
                ProgressView("Connecting…")
            } else if client.rackets.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for a racket nearby…").foregroundStyle(Theme.text)
                }
            }
            ForEach(client.rackets) { racket in
                Button { chosen = racket } label: {
                    HStack {
                        Label(racket.name, systemImage: "figure.tennis").foregroundStyle(Theme.text)
                        Spacer()
                        if chosen == racket { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                    }
                    .card()
                }
            }
            if let racket = chosen ?? (client.rackets.count == 1 ? client.rackets.first : nil) {
                TextField("Code from the racket iPhone", text: $code)
                    .keyboardType(.numberPad)
                    .font(.title2.weight(.bold)).monospacedDigit()
                    .card()
                Button("Connect") { client.connect(to: racket, code: code) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(code.count != 6)
            }
            Spacer()
        }
        .padding(20)
    }
}
