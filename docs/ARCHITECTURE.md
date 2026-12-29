# Architecture

```
CoreMotionService (sensor queue)
      | MotionSample, never altered
TrainingPipeline --> SampleFileWriter (.ntks file, raw samples)
      |-- CoordinateMapper --> RacketPose --> RacketSceneView (3D)
      |-- TranslationTracker --> ShotEngine --> Shot (hit, ball flight, landing)
      |-- LowPassFilter --> SwingDetector --> SwingEvent + SwingMetrics
      |-- ScreenServer --> web page (HTTP + WebSocket) or second iPhone (TCP + Bonjour)
      `-- LiveSnapshot --> TrainingController --> screens
```

Camera Training is a second chain with the same court and screens:

```
BodyCameraService (rear camera: body from BlazePose or Vision, racket from Core ML)
      | BodyReading, picture points only
CameraRelay --> BodyCalibration --> BodyProfile (limbs, room, positions, object)
      `-- CameraPlay: BodyTracker --> stance
                      |-- HeldObjectTracker --> racket pose --> CameraSwingDetector --> Shot
                      `-- BodyFigure --> second screen
```

| Folder | Contents |
| --- | --- |
| `Core`, `Domain` | Maths, calibration, detection, metrics, file format. No UI or sensor imports; also built by `Package.swift` |
| `Services` | Core Motion, Core Haptics, SwiftData, preferences |
| `Visualization` | RealityKit racket and scene |
| `Features` | One folder per screen, with its controller |
| `App` | Start-up, tabs, theme |

## Measured, estimated, simulated

- **Measured:** sensor samples and arithmetic on them.
- **Estimated:** racket pose, hand movement, head path and speed, swing phases and contact zone.
- **Simulated:** the ball: hit, flight, net, bounce and landing. Marked in the app.

## Coordinate systems

- **Device:** x right, y to the top edge, z out of the screen.
- **Racket:** y from grip to tip, z out of the face on the screen's side, x across the face.
- **Reference:** Core Motion's `xArbitraryZVertical`. z is up, the heading is arbitrary.
- **Scene:** x right, y up, z towards the player.

Calibration finds device to racket. Upright, gravity gives the long axis. Tipping forward
turns the racket around its x axis, which fixes the rest. The heading ("forward") is taken
when recording starts or resumes. All rotations are quaternions.

## Decisions

- **iOS 17** is the oldest version with both SwiftData and Observation. RealityKit is used
  through `ARView` in non-AR mode, because `RealityView` needs iOS 18.
- **Hand movement is estimated per swing.** Acceleration is integrated twice, which drifts
  quickly, so the speed left over at the next still moment is taken as error and removed,
  shared out evenly over the movement. In a real rhythm session this cut the error from about
  1.5 m to 0.3 m per swing. The racket stays where the hand stops. Each new movement also
  drops 40% of the old offset, or the rest would add up. Replay also uses the still moment after the swing and is more accurate than live.
- **Core Motion's acceleration is the opposite of the real one.** Pushed right, the phone
  reads negative x. Raw samples keep the reported sign; `physicalAcceleration` turns it
  round. A real recording in `Tests/CoreTests/Fixtures` guards this.
- **The ball is tossed up** and is at its highest point, so at rest, on the last beep. It is
  drawn onto the racket in the last 0.15 s and always hit in the middle.
- **Power assist changes only the ball**, never racket data. It multiplies racket speed and
  pulls the launch angle towards one that lands deep. Left and right are untouched.
- **The racket phone serves the web page itself**, so no server or internet is needed. The
  whole flight is sent once at the hit, so it never stutters. A six-digit code keeps
  strangers in the same network out; the connection itself is not encrypted.
- **The rhythm never waits for a pose.** It only waits for a high ball to land.
- **The net is where the racket points** when a session starts. The earlier guess from any
  pose was more than 90° wrong in one real session.
- **Short pauses count.** Two real sessions had no still moment in over two minutes. A pause
  of 0.12 s now removes a speed estimate that can't be true (more than 0.35 m/s).
- **Camera and motion sensors work together.** Motion sensors carry the fast swing, the
  camera corrects position and speed whenever it can see. Both measure "up"; if they
  disagree by more than 12°, the camera is ignored.
- **Lesson limits come from one player's real forehands**, not from a coach.
- **In a rally the host's phone decides.** Each phone finds its own hits; the guest's times
  are converted with a clock offset taken from the fastest message.
- **The hit is the moment of highest head speed towards the net**, or simply of highest
  speed when a swing goes up, down or sideways. Only the time near the beat or the press counts.
  Taking the exact press would be too random: a fast racket turns about 45°
  in 0.04 s. The face angle is never corrected.
- **Shots store the ball's launch, not its path.** The flight is recomputed, always the same.
- **Volume buttons** are read from volume changes, because the official API only works with
  the camera running. This is for testing; App Review guideline 2.5.9 probably rules it out.
- **No magnetometer**, so nearby metal and magnets can't disturb the heading. The price is
  slow heading drift; "Set current direction as forward" corrects it.
- **Raw samples in their own file**, 112 bytes each (about 40 MB per hour at 100 Hz),
  written once a second. After a crash the session is rebuilt at the next launch.
- **Preferences in UserDefaults, not SwiftData.** They are one small value, needed before
  the database opens.
- **Swing count trails by about 0.7 s**, because a swing is judged once it is over. This
  keeps a backswing from being counted as a swing.

- **BlazePose runs directly on Apple's AI chip**, rebuilt from Google's own files, without the
  MediaPipe library. Apple's model finds the player once; then each picture tells where to cut
  out the next.
- **The picture gives the place, the model the depth, the calibration the size.** Limbs keep the
  length measured in calibration. With Apple's model, depth is only guessed from how short a limb
  looks. Everything is scaled by the height the player enters.
- **A swing is measured when it is over**, with the pictures before and after each moment. One
  picture can't tell whether the racket points towards or away from the camera, so the most
  plausible way through the whole swing is taken, using forearm and knuckles.
- **Screens show a prediction** of up to 0.1 s ahead to hide the delay. Measurements never use it.
- **The app rests to stay cool:** 60 pictures per second, up to 120 during a swing, 30 when the
  phone gets warm. The exact model gives way to the faster one if the phone can't keep up.
- **Positions are compared with the player's own**, learned in calibration, not with fixed limits.
- **The racket is looked for in a close-up around the hand, turned upright.** This makes it
  larger for the detector, and only an upright box says how wide the racket looks.
- **The face angle comes from the width:** half as wide means turned by 60°. Open and closed
  look the same, so the ball is hit with a square face and the angle is only shown.
- **The camera stands at the net**, so without depth it sees little of the speed towards the net;
  with Apple's model the speed is therefore shown with "≥". The hit is where the racket reaches
  furthest out to its side.
- **Short exposure before many pictures.** Exposure starts at 1/1000 s and gets longer only when
  it is too dark.

## Known limitations

- Camera Training has been tested with a simulated player and the detector with a few pictures,
  never on an iPhone. The app part was only checked against stand-ins for Apple's frameworks.
- In very fast swings the racket is often too blurred to be found. It then follows the forearm
  and no face angle is shown.
- The detector knows rackets, but no pans or table tennis bats. It finds them only when it takes
  them for something similar; otherwise choose the object by hand after calibration.
- Camera swings are not saved in History.

- Detection thresholds are reasoned starting values. They have only been tested with
  synthetic data, never with labelled tennis recordings.
- Fast swings may exceed the sensors' range. Probable clipping is flagged with "≥", but the
  detection of clipping is itself a rule of thumb.
- "Estimated contact zone" is 0.03 s either side of peak angular speed. There is no ball,
  so contact can't be known.
- The camera tracking, the two-player connection and the animations have only been tested
  with simulated data, not on devices.
- With "Steps" on, expect more heat and battery use. Dark or bare rooms may not work.
- The phone can't see feet, body or eyes. Stance is shown, not checked.
- Rally balls are always helped: speed and direction are kept playable.
- Hand movement is off by roughly 10 to 50 cm per swing, more without a pause of about a
  quarter of a second between swings. Walking isn't tracked. This is an expectation, not yet measured.
- The ball assumes a centre hit, a hard court and an average racket. 1° of face angle moves
  the landing by about 40 cm over the full court, so small calibration errors matter.
- For steep and sideways swings the tap comes up to 0.3 s late in rhythm mode, because the
  racket drop before a forehand looks the same at first.
- Spin does not slow down in the air. Off-centre hits and wind are not simulated.
- Strings, racket weight and the player's grip strength are not considered.
- The heading drifts slowly; long sessions may need "Set current direction as forward".
- Shots in sessions recorded with version 0.1 went the wrong way and are not corrected.
- The racket on a second screen trails by at least 0.05 s plus the network's delay.
- Browsers may dim a tablet's screen, because the page isn't served over HTTPS and so can't
  keep it awake. Raise the tablet's auto-lock time.
- Bluetooth headphones delay the beeps. Use the phone's speaker.
- Two strokes less than 0.9 s apart count as one.
- Calibration is only as good as the player's upright pose, typically a few degrees.
- Handedness is stored with each session but does not change any calculation yet.
- Haptic cues shake the phone slightly, and that is visible in the raw acceleration.
- Technique feedback is limited to consistency. What counts as a correct swing has not been
  defined, so nothing claims to judge it.

## Next

1. Tune detection, hand movement and hit timing with exported sessions from real swings.
2. Backhand, then serve.
3. Measure real sensor limits, battery use and heating.
4. Compare swings side by side.
