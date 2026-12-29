# Nikko Tennis KIT (NTK-002)

A native iPhone app that turns the phone, mounted on a tennis grip, into a swing trainer.
It records real motion sensor data, detects swings, and shows and replays them on a
virtual 3D racket. A simulated ball flies off the racket over a full-size 3D court. It works offline and needs no other electronics.

## Run it on your iPhone

You need Xcode 16 or later and an iPhone with iOS 17 or later.

1. Open `NikkoTennisKit.xcodeproj`.
2. Select the **NikkoTennisKit** target, open **Signing & Capabilities** and choose your team.
   If the bundle identifier is taken, change it to one of your own.
3. Connect the iPhone, select it at the top of the window and press **Cmd+R**.
4. The first time, iOS may ask you to turn on Developer Mode (Settings > Privacy & Security)
   and to trust your certificate (Settings > General > VPN & Device Management).

The simulator has no motion sensors. The app says so there and never invents values.

## Playing

- **Start:** after the countdown, point the racket at the net and hold still. Two pulses
  confirm the direction.
- **Timing:** Easy finds your best moment near the last beep, Normal allows about 0.15 s,
  Exact takes the racket as it is on the beep or press.
- **Steps:** follows you along the baseline with the rear camera. The cradle must leave the
  camera free. Only positions are stored, never pictures.
- **Lessons:** forehand in four steps, distance, direction, topspin and backspin.
- **Two players:** Home > Two players on both iPhones. One starts, the other joins with the
  code. A shared screen shows both sides.

## Camera Training: no phone in the hand

Home > **Camera Training**. The iPhone stands at hip height next to your screen, rear cameras
facing you, and watches body and racket. Phone-as-racket training works as before.

1. Choose the camera and speed (the app lists what your iPhone offers), your hand and height.
2. Tap **Screen** and open the court on a second screen.
3. **Start calibration** and follow the voice, about two minutes: stand, arms out, walk left
   and right out of the picture, side-on, open and closed stance, squat, show your racket.
4. **Accuracy check** asks for each position twice and counts how many it recognises.
5. **Play**: swing whenever you like, with a racket, a bat or pan, or the bare hand.

**Body model:** BlazePose 3D is the default; switch to Apple's model on the same page to compare.
Each needs its own calibration.

Bright light matters most. Calibrate again after moving the phone.

## Second screen

In Train, tap **Screen** and turn it on. iOS asks once for access to the local network.

- **Any browser:** scan the QR code with a tablet or phone, or type the address and code.
- **Another iPhone:** install the app there too, open Train > Screen > **Be the screen**.

Both devices must be in the same network. A personal hotspot works; no internet is needed.

The page is built from `webscreen/` into `NikkoTennisKit/Resources/SecondScreen.html`.
After changing it: `cd webscreen && npm install && npm run build`.

## Test

```sh
swift test        # maths, calibration, detection, storage format, replay
xcodebuild test -project NikkoTennisKit.xcodeproj -scheme NikkoTennisKit \
  -destination 'platform=iOS Simulator,name=iPhone 16'   # the above plus the database
```

Use any simulator name listed by `xcrun simctl list devices available`.

## More

- [Architecture, decisions and limitations](docs/ARCHITECTURE.md)
- [How every metric is calculated](docs/METRICS.md)
- [Device test checklist](docs/DEVICE_TESTING.md)

The object detector is YOLOX-S by Megvii, [Apache License 2.0](docs/licenses/YOLOX-LICENSE.txt),
converted with `tools/convert_detector.py`. The body model is BlazePose by Google, the one behind MediaPipe,
[Apache License 2.0](docs/licenses/Apache-2.0.txt), converted with `tools/convert_blazepose.py`.
