# Architecture

```
CoreMotionService (sensor queue)
      | MotionSample, never altered
TrainingPipeline --> SampleFileWriter (.ntks file, raw samples)
      |-- CoordinateMapper --> RacketPose --> RacketSceneView (3D)
      |-- LowPassFilter --> SwingDetector --> SwingEvent + SwingMetrics
      `-- LiveSnapshot --> TrainingController --> screens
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
- **Estimated:** racket pose, head path, swing phases and contact zone. Marked in the app.
- **Simulated:** nothing in this version. There is no virtual ball.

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
- **The hand stays fixed in space.** Position would need acceleration integrated twice,
  which drifts by metres within seconds. Orientation is reliable, position is not.
- **No magnetometer**, so nearby metal and magnets can't disturb the heading. The price is
  slow heading drift; "Set current direction as forward" corrects it.
- **Raw samples in their own file**, 112 bytes each (about 40 MB per hour at 100 Hz),
  written once a second. After a crash the session is rebuilt at the next launch.
- **Preferences in UserDefaults, not SwiftData.** They are one small value, needed before
  the database opens.
- **Swing count trails by about 0.7 s**, because a swing is judged once it is over. This
  keeps a backswing from being counted as a swing.

## Known limitations

- Detection thresholds are reasoned starting values. They have only been tested with
  synthetic data, never with labelled tennis recordings.
- Fast swings may exceed the sensors' range. Probable clipping is flagged with "≥", but the
  detection of clipping is itself a rule of thumb.
- "Estimated contact zone" is 0.03 s either side of peak angular speed. There is no ball,
  so contact can't be known.
- Two strokes less than 0.9 s apart count as one.
- Calibration is only as good as the player's upright pose, typically a few degrees.
- Handedness is stored with each session but does not change any calculation yet.
- Haptic cues shake the phone slightly, and that is visible in the raw acceleration.
- Technique feedback is limited to consistency. What counts as a correct swing has not been
  defined, so nothing claims to judge it.

## Next

1. Tune detection with exported sessions from real swings.
2. Measure real sensor limits, battery use and heating.
3. Compare swings side by side.
