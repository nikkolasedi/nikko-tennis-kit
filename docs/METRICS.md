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
