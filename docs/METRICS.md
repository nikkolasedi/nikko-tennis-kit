# Metrics

Units inside the app and in exports: seconds, radians, rad/s, and g (1 g = 9.80665 m/s²).
The screens show degrees and °/s. Peaks and averages use unfiltered samples; the 12 Hz
low-pass filter is only used to find swings.

| Metric | Definition | Status |
| --- | --- | --- |
| Angular speed | `sqrt(x*x + y*y + z*z)` of the rotation rate | Measured |
| Acceleration magnitude | Same, of user acceleration (gravity removed) | Measured |
| Swing duration | End minus start. Start: filtered speed rises above 2.5 rad/s. End: it stays below for 0.7 s, counted from the last moment above | Measured |
| Peak angular speed | Largest value in the swing | Measured |
| Average angular speed | Trapezoid integral over time divided by duration | Measured |
| Peak acceleration | Largest value in the swing, at the phone, not at the racket head | Measured |
| Preparation | Start until filtered speed last rises above 30% of the peak | Estimated |
| Acceleration | From there to 0.03 s before the peak | Estimated |
| Follow-through | 0.03 s after the peak until speed falls below 30% of it | Estimated |
| Orientation variation ("largest turn") | Largest angle between the first orientation and any later one, 0 to 180° | Measured |
| Swing count | Complete swings that pass every check in `SwingDetectionConfiguration` | Rule-based |

## Consistency

For at least three complete swings, take the coefficient of variation (sample standard
deviation divided by mean) of:

1. peak angular speed
2. active time (acceleration plus follow-through)
3. orientation variation

`score = 100 * (1 - mean of the three)`, limited to 0...100. It describes repeatability,
not quality: a bad swing repeated exactly scores 100.

## Shots

Racket values are estimated, ball values simulated. Court axes: origin on the ground below
the middle of the net, x right, y up, z towards the player.

| Value | Definition |
| --- | --- |
| Racket head speed | Phone speed from integrated acceleration, plus rotation rate times the distance from phone to head centre |
| Hit moment | Highest head speed towards the net; for steep or sideways swings, highest head speed. Searched from 0.60 s before to 0.45 s after the last beep, or 0.35 s before to 0.20 s after the press (Easy); 0.15 s either side, or 0.12 s before to 0.08 s after (Normal); that moment itself (Exact) |
| Timing | Hit moment minus beat. Less than 30 ms counts as on time |
| Ball speed | 1.4 times the racket speed along the face normal (rebound factor 0.40), friction of 0.5 across it, after power assist |
| Power assist | 17 m/s divided by the middle peak forward speed of three calibration swings, from 1 to 8. Adjustable on the Train screen |
| Net help | Moves the launch angle 65% of the way to one that lands deep. Full from 15° down to 30° up, none beyond 30° down and 50° up |
| Highest point | Of the flight before the first bounce |
| Flight | Gravity, drag (0.55) and lift from spin, in 0.005 s steps |
| Bounce | Restitution 0.75, friction 0.6 |
| In | First bounce inside the opponent's singles court, lines included |
| Over the net | Gap between the ball and the top of the net where it crosses |

## Lessons

Angles between the racket and the wanted direction; x is the racket side. Starting values
from one player's forehands, to be reviewed by a coach.

| Step | Good when |
| --- | --- |
| 1 Racket back | Strings within 55° of the ground, tip within 55° of straight behind |
| 2 Pull forward | Strings within 32° of the net, tip within 55° of sideways |
| 3 Push through | As step 2, and the hand has gone 18 cm towards the net |
| 4 Finish | Racket across the body, tip pointing back |
| Full swing | Step 1 within 1 s before the stroke, step 2 during it, the head 22 cm towards the net with the strings facing it, then step 4 |

Single steps must be held for 0.25 s, starting from the step before. In a real session with
nine full swings eight passed; in one where the player stopped in front, none did.

## Camera Training

All ESTIMATED from picture points and the player's height.

| Value | How |
| --- | --- |
| Racket speed | BlazePose: highest speed of the middle of the face in space around the hit, averaged over about 45 ms. Within about 20% for simulated forehands from 10 to 34 m/s; not yet compared with a real measurement. Apple: only across the picture, so a lower limit |
| Path | Rise of the face at the hit against that speed |
| Face angle | acos(seen width / real width); 0° is flat towards the camera. Only when the racket was seen within 0.06 s of the hit |
| Shoulder turn | Direction of the line between the shoulders |
| Stance | The learned position with the smallest distance over shoulder and hip turn, both feet and hip height; none if two fit about equally |
| Calibration score | 40% how clearly the joints were seen, 30% how still, 30% how different from the other positions |
