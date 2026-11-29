# First hardware session (M1/M2)

A checklist for the first time the PS VR2 is connected to the Mac. Everything here is read-only
toward the headset except brightness; nothing is flashed or reconfigured. Close GAV and any other
PS VR2 app first: the headset's USB interfaces are claimed exclusively.

## 1. Connect

- Sony's PC adapter, with its power brick. DisplayPort cable to a Thunderbolt/USB-C port (a USB-C to
  DisplayPort cable or adapter), USB cable to a **USB 3** port.
- Check the link: `system_profiler SPUSBHostDataType | grep -A8 -i "PS VR2"`, and look for a 5 Gb/s
  `Link Speed`. 12 Mb/s means a USB 2 path.

## 2. Probe

```sh
cd core
cargo run -p halliday-probe -- list
cargo run -p halliday-probe -- info
cargo run -p halliday-probe -- stream -s 10
```

Expect: `High` or `Super` speed, a firmware version (6.x or newer works with the Linux drivers; older
than 5.00 is pre-PC firmware), calibration block version ≥ 4, IMU near 2000 Hz, SLAM near 60 Hz,
and the pose changing as the headset moves.

## 3. Record reference streams

Each with a note saying what was done. These become the replay fixtures for tracking work.

```sh
cargo run -p halliday-probe -- stream -s 20 -r ../recordings/still-on-desk.hrec -n "headset still on the desk"
cargo run -p halliday-probe -- stream -s 30 -r ../recordings/head-turns.hrec   -n "worn, slow yaw left/right, then pitch"
cargo run -p halliday-probe -- stream -s 30 -r ../recordings/walk.hrec         -n "worn, step forward 1 m and back"
cargo run -p halliday-probe -- replay ../recordings/head-turns.hrec
cargo run -p halliday-probe -- track  ../recordings/head-turns.hrec
```

`track` reports the head tracker's prediction error. It should be far below the "without
prediction" figure (synthetic tests reach under 0.15° against ~1.4° of motion between poses).

**Check the frame conventions** while streaming (`stream` prints tracking-space values): stepping
forward should make z more negative, standing up should raise y, and the tracker's yaw should grow
when turning left. Monado rotates the SLAM orientation by a 90° correction but leaves position
unrotated; this is where that gets confirmed. Also check the head offset: Monado puts the eye center
~10 cm behind the SLAM origin (+z), so turning in place should swing the reported position a little.

`recordings/` is git-ignored. Keep the files; pick short, small ones to commit as test fixtures later.

## 4. Display

- `build/halliday --probe` should list a 4000×2040 display tagged "looks like a PS VR2", and
  `make run` should log `[display] headset display found` and open full screen on it.
- In System Settings → Displays, set the PS VR2 display to 120 Hz and note which modes it offers.

## 5. Controllers (feasibility only)

- Put a Sense controller in pairing mode (hold Create + PS until the light blinks) and try pairing it
  in System Settings → Bluetooth.
- Note whether it pairs, what name it shows, and whether it stays connected. This decides the
  controller plan (PLAN.md §5).

## 6. Baseline

- Run GAV (`open reference/gav-psvr2-player-mac/player/PSVR2Player.app`) to see the known-good
  experience, and note how it feels.

## 7. Games (re-check of bulk 12)

Bulk 12 was passed in the desktop view only. On the headset, with the Unity game (and the OpenGL game):

- The frame rate at 90 and 120 Hz, and the log's `pose to eyes` and `window frames` lines (on a
  stand-in display: 37.5 ms at 90 Hz; the Unity game about 104 frames/s at 120).
- Motion to photon with real tracking: turn the head quickly and note any lag or judder.
- Hands placed by the mouse (⌥ / ⌥⇧, the wheel, H) and the trigger, as seen from inside the game.
- Pointing at a game's overlay that takes the mouse (`vrtest`'s green panel).
- Esc over the game: the dimmed world, the bar, and back.

## 8. Results of the first session (2026-11-12)

The PS VR2 on Sony's PC adapter, an M2 Pro.

**The headset.** USB 5 Gb/s. Firmware 07000102. Its SLAM records start with `SLP\x01`, not `SLA`
(the parser takes both); 512 bytes, about 60 a second, sent whether worn or not. IMU about 2000 Hz.
The display is "PS VR2", 4000 × 2040 at 120 Hz (90 offered), and macOS drives it directly (Metal's
HUD says "Direct"; `MTL_HUD_ENABLED=1`).

**What worked at once.** The world stays still as the head turns; the picture and the lens
correction are right. The position's axes are as Monado maps them: `halliday-probe axes FILE` fits
a head turning about the neck, and the reading in use leaves 2.75 mm where the next leaves 19.

**What had to be fixed** (all in this session's commit):

- The window was placed at twice the display's origin (no screen, 0 Hz): its frame is now set in
  global coordinates.
- The view's display link ticked at 60 Hz: frames are paced by a CVDisplayLink for the headset's
  display (119.9 a second).
- The borderless window refused the keyboard, and nothing could capture the mouse on a display
  nobody sees: `HeadsetWindow`, and being the active app is the capture.
- The dock and Home glided after every head turn: they follow a point near the neck.
- Panels shimmered as the head moved: four samples per pixel for layers.
- Panels flickered wherever the pointer crossed them while the head moved. Two causes: a panel's
  picture was written into its texture from the CPU while a frame was reading it, and Home took 9
  to 13 ms to redraw whole on every change of hover, so frames were dropped. Uploads go through
  the GPU's queue; a hover on Home redraws only the controls it touches.
- The eyes were a fixed 64 mm apart: the headset's IPD dial is used.
- The position was held between SLAM poses (60 Hz steps, 50 ms late): it is predicted, through a
  pivot at the neck. On the first recording worn, 1.0 mm mean at the time a frame is shown,
  against 3.8 mm held.
- Frames are shown 16.7 ms after the display link's output time, 20 to 24 ms after they are
  started, not the 12 the pose was predicted for: the delay is measured and predicted across, plus
  6 ms found by eye with the `[` and `]` keys (the panel's own delay).

**The bottom cameras, measured the same day** (three captures of spots with `--camera-dump`;
ROADMAP W11 "E.2 in detail" has the tables). Camera mode 1's two pictures are a rectified pair, a
plain pinhole each: focal length 365 px over 640 (82° across, good to about 3 %), the cameras
79.7 mm apart, looking 15.4° below the head's forward, the left one 4 cm left of, 1.7 cm below and
9.5 cm ahead of the point the head's pose is of (good to about 1 cm). Found by fitting the
controllers' LED layout to the spots, 1 px left over; `halliday-probe hands FILE --fit` and
`--mount` repeat it. With those, a controller's place comes out steady to 0.2 to 0.5 mm from frame
to frame at arm's length, in the exposures that show its LEDs (under half, until the pulses are
in step). Also found: after 71 minutes the headset's 32-bit clock wraps, and exposure times came
out 4 295 s in the past (fixed).

**Left open.**

- **Vibration.** With about 34 ms between a frame's pose and the eyes, panels don't stay locked
  when the headset shakes; no prediction follows a vibration that far. The delay has to come down.
  A sweep showed frames started 5 to 6 ms later being shown 13 to 14 ms after their start, but the
  pacer built on that (`--pace`, off by default) showed every frame a refresh late at any lead
  under 23 ms; why isn't known. Next: a small test that presents plain frames to the headset and
  logs when each is shown, to learn the display's timing before touching the frame loop again.
  Parked on 2026-11-12: the Mac was under other load during the session, which may
  be part of it. To judge again on a quiet machine.
- **Sharpness.** The eye picture is 2304 × 2304 on an even grid, about 14 pixels a degree in the
  middle where the panel shows over 20. Proposed: cast the scene's rays in the lens's own shape
  (docs/ROADMAP.md, "Needs hardware").
- **Redraws.** The dock and a whole Home still take up to 19 ms to redraw now and then.
- **The controllers' place, live.** It is solved from recorded spots only; in the app the saber
  still leaves from a guessed place beside the body (ROADMAP W11 E.2, "Next").
- A calm recording (seated, slow head turns): `recordings/calm-turns.hrec` was taken with the
  headset off. Sections 3 to 7 above are still to do.
