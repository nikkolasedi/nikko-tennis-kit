# Device test checklist

Note the iPhone model and iOS version. Start with slow swings. Use a wrist strap, check the
phone lock before every set, and keep people out of the swing area.

## First run
- [ ] App launches; Home shows "Motion sensors: Available"
- [ ] Train: the racket follows the phone. Tip up is up, tilting forward moves it away from you, tilting right moves it right
- [ ] Values change when the phone moves and settle near 0 °/s and 0 g at rest

## Calibration
- [ ] Completes in the cradle, with two pulses after each step
- [ ] Repeated three times, the reported offset stays within a few degrees
- [ ] Holding the phone flat, or twisting instead of tipping, gives a clear error
- [ ] Phone deliberately mounted slightly crooked: the racket still looks right

## Ball and court
- [ ] Settings: "Hand to phone" matches the measured distance
- [ ] Move the hand about 50 cm right and back, starting and ending still: the racket does the same
- [ ] Rhythm: three beeps, swing on the last; tap and ball come at the swing; it keeps going by itself
- [ ] After a hit, hold the racket in any pose: it stays there on screen and the next hit still goes where you aim
- [ ] Straight up, straight down and sideways swings send the ball that way
- [ ] Power and rhythm sliders work during a session
- [ ] No swing: "No swing at the gold beep", and the rhythm returns
- [ ] Volume button: every press gives a tap, sound and ball, 10 times in a row, up and down
- [ ] The volume is back to its old level after Stop
- [ ] Face open: ball goes higher. Face closed: lower or net. Face turned: ball goes that way
- [ ] Replay: ball meets the racket and lands where it did live

## New in 0.5
- [ ] Start: aiming at the net gives two pulses; the racket on screen points at the net
- [ ] Flat push without turning: ball flies straight ahead with little spin
- [ ] Timing: Easy, Normal and Exact feel different
- [ ] Steps on: walk 1 m right and back slowly; the racket does the same. Then swing: no jump
- [ ] Steps on for 10 minutes: note heat and battery
- [ ] Calibration: the animation is clear without reading the text; forehand and backhand
- [ ] Each lesson: a good repeat counts, a wrong one gives a fitting hint
- [ ] Targets light up; hitting them counts
- [ ] Two iPhones: connect, both aim, first serve, rally, score; one app closed and reopened
- [ ] Shared screen during a rally shows both sides

## Camera Training
Note light, distance and what is in the hand.
- [ ] The lines lie on your body, with the phone upright and sideways
- [ ] Status shows about the chosen fps; note "analysed" and the exposure
- [ ] Note model name, ms and delay for BlazePose and Apple
- [ ] Same moves with both models: which figure copies you better, front and side-on
- [ ] Swing speed: compare 10 forehands with a radar, a sensor or the phone-as-racket mode
- [ ] Calibration finishes by voice alone from 3 m away; note any step that hangs
- [ ] Racket, bat or pan, and bare hand are each recognised in the last step
- [ ] Accuracy check: note the result for each position
- [ ] The figure on the second screen copies arms, legs, turn and steps, not mirrored
- [ ] The green box sits on the racket when held still, slanted and during slow swings
- [ ] 10 forehands and 10 backhands: note counted, missed and mixed up
- [ ] Walking around for a minute: note false swings
- [ ] 10 minutes of play: note heat and fps at the end
- [ ] Afterwards Train still works as before

## Second screen
- [ ] Tablet or computer opens the page from the QR code; the racket follows the phone
- [ ] A wrong code is refused
- [ ] Second iPhone finds the racket and connects with the code
- [ ] Ball, landing and result match the racket phone
- [ ] Racket phone to the Home Screen and back: the screen reconnects by itself
- [ ] Works over the racket phone's hotspot
- [ ] Note how far the racket trails behind on screen

## Recording
- [ ] 10 slow and 10 normal swings, 2 to 3 s apart: note counted versus real
- [ ] Walking around and handling the racket for a minute: note false swings
- [ ] Pause and resume; stop; the session appears in History
- [ ] Replay matches what you did; swing markers sit on the swings
- [ ] Export as JSON and share the file

## Interruptions
- [ ] Control Center opened while recording: recording continues
- [ ] Go to the Home Screen while recording: it is paused and saved on return
- [ ] Phone call while recording
- [ ] Force-quit while recording: the session returns as "Recovered"

## Endurance
- [ ] 30-minute session: battery used, warmth, sampling rate and gaps in the session details
- [ ] 3D view stays smooth
- [ ] Repeat on another iPhone model if possible
