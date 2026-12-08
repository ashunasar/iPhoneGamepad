# Driving Cockpit mode

Driving Cockpit is a second controller mode for racing and driving games. It
keeps the existing Bluetooth transport and Xbox-compatible report: the cockpit
looks like a wheel and pedals, but the host still sees the same gamepad. It does
not claim racing-wheel identity, force feedback, or game telemetry.

Switch with one tap on the toolbar's mode switch (**Gamepad | Cockpit**). Switching
releases all input.
The Standard Controller, its Forgiving setting, and its saved layout are
unchanged and independent.

## Status

| Part | State |
|---|---|
| Wheel + pedals vertical slice | Built, core tests passed, unsigned device build passed (earlier revision). Not yet tested on a phone. |
| Motion steering, actions, profiles, settings, monitor, layout editor, transmission changes | Implemented; core tests and unsigned device build pass. Reported working on a phone with GTA V under Wine, except quick flicks. |
| Quick-flick peak preservation, low-latency request | Implemented; core tests and unsigned device build pass. **Not yet verified on a phone.** |
| Physical behavior and game compatibility | **Not verified.** See the checklist at the end. |

## Output mapping

| Cockpit input | Report field | Range |
|---|---|---|
| Steering (any source) | Left stick X | −32767…32767 (full 16-bit wire resolution), +right |
| Accelerator | Right trigger | 0…1023 (10-bit) |
| Brake | Left trigger | 0…1023, independent of the accelerator |
| Look stick (optional) | Right stick X/Y | −32767…32767, +Y is down |
| Action buttons | A, B, X, Y, LB, RB, View, Menu, Guide, L3, R3, D-pad | digital |

The report's descriptor, report IDs, UUID representation, device identity, and
16-byte packet layout are unchanged. The report keeps full-resolution values
internally; the 8-bit accessors used by the Standard Controller produce exactly
the bytes they did before (covered by a test over every 8-bit value).

The underlying HID publication still depends on the experimental, undocumented
iOS behavior described in [Bluetooth architecture](BLUETOOTH.md).

## Steering

Three mutually exclusive sources, chosen per profile, each producing −1…+1:

- **On-screen wheel.** The initiating finger owns the wheel. Touching it does
  not move it; only angular movement after the grab rotates it. Angles are
  unwrapped across the ±180° boundary, so multi-turn ranges work. Within 20% of
  the radius around the hub the finger angle is unstable, so movement there
  re-anchors instead of jumping. *Rotation range* is lock to lock: 540° means
  ±270°. A normal lift returns to center at the *return speed*; a cancelled
  touch centers immediately.
- **Motion.** See below.
- **Left analog stick.** Horizontal travel from where the thumb lands.

Shared shaping, in order: invert → dead zone → response curve (exponent; 1 is
linear) → sensitivity (gain, saturating at full lock; below 1 limits maximum
output). No steering assist is applied.

## Motion steering

Uses Core Motion device-motion **gravity** (fused accelerometer and gyroscope),
not integrated angular velocity, so it does not drift. Steering is the phone's
rotation in the plane of the screen, like turning a wheel, relative to an
explicit neutral. Tilting the phone back does not steer, so any comfortable
holding angle works. The device-to-screen transform is separate for landscape
left and right.

- *Travel for full lock* (±10–90°) is independent of the wheel's range.
- *Smoothing* is an exponential filter scaled by the real time between samples,
  so its response does not depend on the sample rate. 0 disables it.
- Below about 0.35 g of in-plane gravity (within roughly 20° of flat) the
  rotation cannot be measured and output is neutral.

Safety policy:

1. Output is neutral until the player sets a center with the cockpit's center
   button.
2. Calibration needs a fresh sample, records it as neutral, and resets the filter.
3. After any interruption (leaving gameplay, opening settings, backgrounding,
   reconnecting, restarting sampling, or a gap over 0.25 s between samples),
   output is neutral until the phone is back within 8% of center, then resumes
   from the current position without a jump.
4. Switching landscape orientation discards the calibration.
5. Sampling runs only while the cockpit is in front, gameplay is active, and the
   profile uses motion steering.

## Pedals

Values come from finger position, not touch force: the bottom of the pedal is 0
and the top is full, and the fill rises to meet the thumb. A resting zone at the
bottom reads exactly 0 and a zone at the top reads exactly full, both adjustable.
Then the response curve and sensitivity apply. Each pedal is owned by its
initiating finger, follows that finger outside its frame, and releases on lift
or cancellation. Both pedals and steering work together. No brake assist is applied.

Wheel steering with both pedals needs three fingers, so the wheel layout suits a
phone on a stand or table. The handheld (motion) layout puts the brake and
accelerator under the two thumbs.

## Actions and bindings

Each action button has three separate parts:

- **Action**: what it means (Horn, Gear up, Custom, …).
- **Output**: one existing controller output, or *Unbound*.
- **Behavior**: *Hold* (pressed while touched), *Tap* (a 100 ms press per touch;
  rapid taps queue as separate presses with a 60 ms gap), or *Latch* (each tap
  latches or releases the controller button).

The report has a fixed set of outputs; more buttons do not create more inputs.
The binding check reports shared outputs, unbound actions, Guide (macOS may take
it first; unverified), opposite D-pad directions (they cancel: the D-pad is one
hat), and latches (the cockpit shows the controller's latch, never the game's
state). A shared output stays pressed until its last source releases. Unknown
controls should stay unbound rather than guessed. Reverse varies by game.

## Profiles

Editable starter templates: GTA V, Euro Truck Simulator 2, American Truck
Simulator, BeamNG.drive, and Generic Racing. Each stores steering, wheel,
motion, pedal settings, bindings and behaviors, layout, feedback, and setup
notes. They are suggested configurations, not verified compatibility.

Profiles can be created from a template, selected, duplicated, renamed, and
deleted. Storage is a versioned JSON archive (`Driving.profiles`), separate from
the Standard Controller layout. Missing fields default, values are clamped,
unknown outputs become unbound, malformed profiles are dropped, duplicate IDs
are repaired, and unreadable data is backed up (`Driving.profiles.unreadable`)
before falling back to the starters.

Game execution path matters: a native macOS game reads the controller through
macOS. A game under Wine/CrossOver, in a VM, or streamed sees it through that
layer, which can change recognition and bindings. GTA V on this project's test
Mac runs through Wine.

## Transmission and reliability

Changes in `GamepadPeripheral` and `GamepadReportBuffer` (they apply to both modes):

- **Identical reports are skipped.** Any change, including a release, is sent immediately.
- **Edges survive backpressure.** Previously a press and release that both
  happened while CoreBluetooth's queue was full were coalesced, and the tap was
  lost. Now a release of a pending press is queued behind it (and a pending
  release is not overwritten by the next press), up to 4 states per
  characteristic. Sustained congestion can still drop intermediate taps; the
  final state is always the newest.
- **Analog peaks survive backpressure.** Previously only the newest stick or
  trigger state was kept while the queue was full, so a quick flick from center
  to full lock and back could reach the host as just "center". Now a turning
  point (an axis that moved at least 1024 of 32767, or a trigger at least 16 of
  1023, and then reversed) is kept as its own state, within the same 4-state
  limit. Movement in one direction is still coalesced to its newest value.
- **Low connection latency is requested** when the host subscribes to its input
  report. The host decides the actual connection interval.
- **No reordering.** Queued states are removed only after CoreBluetooth accepts
  them, and new states never overtake queued ones.
- Motion updates at 60 Hz and touch events drive reports; CoreBluetooth
  backpressure is respected. No latency bound is promised.

Local input is neutralized on touch cancellation, leaving gameplay, opening
settings or the editor, switching mode, profile, steering source, or layout,
host subscription changes, and backgrounding. Latched buttons release too.
Neutral is sent whenever communication is available. A severed radio link cannot
carry a release; what the host does then must be tested physically.

## Live input monitor

Optional overlay (per profile) showing steering, accelerator, and brake as local
input, active outputs, subscribed host count, motion status, and how many input
notifications CoreBluetooth **accepted** per second. Accepted is not delivered;
host and game latency are shown as not available because nothing measures them.

## Checks

```sh
bash Tools/verify-gamepad.sh          # Standard + driving core tests, Mac tools
bash Tools/format-swift.sh --check
xcodegen generate
xcodebuild -project iPhoneGamepad.xcodeproj -scheme iPhoneGamepad \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath .build/release CODE_SIGNING_ALLOWED=NO build
```

## Physical validation checklist

Record iPhone model, iOS version, host OS, and game or emulator for each result.

1. Mac: `GameControllerProbe` lists the controller in cockpit mode.
2. Wheel right → left stick X positive; left → negative; return to center on lift.
3. Accelerator → right trigger, brake → left trigger, each 0…1, smooth.
4. Wheel + accelerator + brake simultaneously with three fingers; a fourth finger
   changes nothing.
5. Motion: set center at a comfortable angle; turning steers with the expected
   sign in **both** landscape orientations; flipping orientation asks for a new center.
6. Motion: open Control Center or switch apps mid-turn → neutral; on return,
   steering stays paused until the phone is near center.
7. Quick full-lock flicks left and right (wheel, motion, and stick) reach full
   lock in the probe, not just center.
8. Rapid Gear +/− taps (5 per second) each register in the probe and in a game.
9. Hold, Tap, and Latch behave as described; a shared output stays held until
   both buttons are released.
10. Background/foreground and settings open/close leave nothing pressed.
11. Disconnect and reconnect a host: no stuck input; motion re-arms; explicit
    disconnects are respected.
12. Turn Bluetooth off on the phone mid-input and observe what the host does.
13. Standard Controller still works, including Forgiving mode and its saved layout.
14. Each game you play, in its actual execution environment (native, Wine, VM,
    or streaming): recognition, steering, both pedals, and each bound action.
15. Monitor: values match the probe; rate shows while moving and drops to 0 at rest.
