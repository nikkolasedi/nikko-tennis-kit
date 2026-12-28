import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsDeletion = false
    @State private var error: String?

    var body: some View {
        @Bindable var preferences = model.preferences
        let locked = model.training.isSessionActive
        NavigationStack {
            Form {
                if locked {
                    Text("Stop the current session to change racket and sensor settings.")
                        .font(.footnote).foregroundStyle(Theme.warning)
                }
                Section {
                    Picker("Playing hand", selection: $preferences.value.handedness) {
                        Text("Left").tag(Handedness.left)
                        Text("Right").tag(Handedness.right)
                    }
                    LabeledContent("Phone orientation", value: "Portrait")
                    LabeledContent("Calibration") { calibrationStatus }
                    Button(model.preferences.value.calibration == nil ? "Calibrate" : "Recalibrate") { model.startCalibration() }
                } header: { Text("Player and grip") }
                .disabled(locked)

                Section {
                    VStack(alignment: .leading) {
                        LabeledContent("Racket length", value: String(format: "%.1f cm", preferences.value.racketLength * 100))
                        Slider(value: $preferences.value.racketLength, in: RacketGeometry.lengthRange, step: 0.005)
                    }
                    VStack(alignment: .leading) {
                        LabeledContent("Hand to phone", value: "\(Format.centimetres(preferences.value.phoneOffset)) cm")
                        Slider(value: $preferences.value.phoneOffset, in: RacketGeometry.phoneOffsetRange, step: 0.01)
                    }
                } header: { Text("Virtual racket") } footer: {
                    Text("A standard adult racket is 68.5 cm. For the phone distance, measure from the middle of your hand to the middle of the phone: it separates turning the racket from moving your hand.")
                }
                .disabled(locked)

                Section {
                    Picker("Ball", selection: $preferences.value.assistEnabled) {
                        Text("Assisted").tag(true)
                        Text("Real").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if preferences.value.assistEnabled {
                        VStack(alignment: .leading) {
                            LabeledContent("Extra power", value: String(format: "%.1f×", preferences.value.assistPower))
                            Slider(value: $preferences.value.assistPower, in: BallAssist.powerRange, step: 0.1)
                        }
                    }
                } header: { Text("Power assist") } footer: {
                    Text("Assisted gives gentle swings more power and helps the ball over the net. Left and right stay yours. Calibration sets the power from three swings. Racket data is never changed.")
                }
                .disabled(locked)

                Section {
                    Picker("Sampling rate", selection: $preferences.value.samplingRate) {
                        ForEach(Preferences.samplingRates, id: \.self) { Text("\(Int($0)) Hz").tag($0) }
                    }
                    VStack(alignment: .leading) {
                        LabeledContent("Minimum swing speed",
                                       value: "\(Format.angularSpeed(preferences.value.minimumPeakAngularSpeed)) °/s")
                        Slider(value: $preferences.value.minimumPeakAngularSpeed, in: SwingDetectionConfiguration.peakRange, step: 0.5)
                    }
                } header: { Text("Sensors and detection") } footer: {
                    Text("Lower the minimum if gentle swings are missed. Swing detection has not yet been validated with real tennis recordings.")
                }
                .disabled(locked)

                Section {
                    Toggle("Beeps and hit sound", isOn: $preferences.value.soundEnabled)
                    if model.haptics.isSupported {
                        Toggle("Haptic cues", isOn: $preferences.value.hapticsEnabled)
                        VStack(alignment: .leading) {
                            Text("Intensity")
                            Slider(value: $preferences.value.hapticIntensity, in: 0.1...1)
                        }
                        Menu("Try a cue") {
                            ForEach(HapticCue.allCases) { cue in Button(cue.title) { model.haptics.play(cue) } }
                        }
                    } else {
                        Text("Haptics aren't available on this device").foregroundStyle(Theme.secondaryText)
                    }
                } header: { Text("Sound and haptics") } footer: {
                    Text("The ball hit always uses full strength. A phone can only give a sharp tap, much weaker than a real hit.")
                }

                Section("Data") {
                    Button("Delete all sessions", role: .destructive) { confirmsDeletion = true }.disabled(locked)
                }

                Section("About") {
                    LabeledContent("Product", value: "NTK-002")
                    LabeledContent("Version", value: version)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Settings")
            .confirmationDialog("Delete all sessions and their recordings?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
                Button("Delete all", role: .destructive) {
                    do { try model.store.deleteAll() } catch { self.error = error.localizedDescription }
                }
            } message: {
                Text("This can't be undone.")
            }
            .alert("Couldn't delete", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    @ViewBuilder private var calibrationStatus: some View {
        if let calibration = model.preferences.value.calibration {
            Text(calibration.createdAt, format: .dateTime.day().month().hour().minute())
        } else {
            Text("Not done").foregroundStyle(Theme.warning)
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}
