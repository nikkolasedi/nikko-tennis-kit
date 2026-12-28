import SwiftUI

struct RallyView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var session: RallySession
    @State private var chosen: ScreenClient.Racket?
    @State private var code = ""

    init(session: RallySession) { _session = State(initialValue: session) }

    var body: some View {
        NavigationStack {
            Group {
                switch session.stage {
                case .lobby: lobby
                case .connecting: connecting
                case .aiming, .waiting, .playing: court
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Two Players")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { session.leave(); dismiss() } } }
        }
        .onDisappear { session.leave() }
    }

    private var lobby: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Each player holds an iPhone with this app. Watch on the phones or on a shared screen, which then shows both sides.")
                    .foregroundStyle(Theme.secondaryText)
                if !session.sensorsAvailable { NoticeBanner(text: "Motion sensors aren't available on this device.", color: Theme.error) }
                if !session.isCalibrated { NoticeBanner(text: "Calibrate first on the Train screen for hits that go where you aim.") }
                Text("How do you reach the ball?").font(.headline).foregroundStyle(Theme.text)
                Picker("Reach", selection: $session.reach) {
                    Text("Just swing").tag(ReachHelp.justSwing)
                    Text("Move to the ball").tag(ReachHelp.moveToBall)
                }
                .pickerStyle(.segmented)
                Text(session.reach == .justSwing ? "Your racket goes to every ball by itself. Only the swing and the timing count."
                     : "Step left or right to within about a metre of the ball. Uses the rear camera and needs free space around you.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
                Button("I start a match") { session.host() }.buttonStyle(PrimaryButtonStyle()).disabled(!session.sensorsAvailable)
                Button("Join a match") { session.join() }.buttonStyle(SecondaryButtonStyle()).disabled(!session.sensorsAvailable)
                Text("The player who starts chooses how the ball is reached. Keep at least three metres between you, and lock the phones well.")
                    .font(.footnote).foregroundStyle(Theme.warning)
            }
            .padding(20)
        }
    }

    @ViewBuilder private var connecting: some View {
        if session.player == .host {
            VStack(spacing: 16) {
                ProgressView()
                Text(session.hint).font(.headline).foregroundStyle(Theme.text)
                if case .failed(let message) = session.screens.state { NoticeBanner(text: message, color: Theme.error) }
                Text("On the second iPhone, open Two players, tap Join a match and enter this code:")
                    .multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
                Text(session.screens.code).font(.system(size: 52, weight: .bold)).monospacedDigit().kerning(6).foregroundStyle(Theme.accent)
                if case .running(let address?) = session.screens.state {
                    Text("For a shared screen, open \(address) in a browser and enter the same code.")
                        .font(.footnote).multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
                }
                if let notice = session.notice { NoticeBanner(text: notice) }
            }
            .padding(20)
        } else {
            RacketSearch(client: session.client, chosen: $chosen, code: $code,
                         instruction: "The other player taps I start a match and tells you the code.")
        }
    }

    private var court: some View {
        VStack(spacing: 12) {
            HStack {
                score("Player 1", session.score.host, isMe: session.player == .host)
                Spacer()
                VStack(spacing: 2) {
                    Text("\(session.score.hits)").font(.title.weight(.bold)).monospacedDigit().foregroundStyle(Theme.accent)
                    Text("rally, best \(session.score.best)").font(.caption).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                score("Player 2", session.score.guest, isMe: session.player == .guest)
            }
            CourtSceneView(geometry: session.geometry) { _ in session.courtFrame() }
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 4) { OriginBadge(origin: .estimated); OriginBadge(origin: .simulated) }.padding(10)
                }
            Text(session.hint).font(.title3.weight(.semibold)).foregroundStyle(session.isMyBall ? Theme.accent : Theme.text)
                .multilineTextAlignment(.center)
            if let notice = session.notice { NoticeBanner(text: notice) }
        }
        .padding(16)
    }

    private func score(_ name: String, _ points: Int, isMe: Bool) -> some View {
        VStack(spacing: 2) {
            Text("\(points)").font(.largeTitle.weight(.bold)).monospacedDigit().foregroundStyle(Theme.text)
            Text(isMe ? "\(name) (you)" : name).font(.caption).foregroundStyle(isMe ? Theme.accent : Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}
