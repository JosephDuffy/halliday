# Halliday — Architecture and Roadmap

*Status: draft, 2026-11-08. Nothing is built yet. This document is the starting point; decisions marked
**(decision)** are recommendations open to change, and items marked **(open)** need research or hardware.*

*State on 2026-11-11: the headset core (M1) is written and tested against synthetic recordings, and
Phase 1's compositor, Mac windows, video player, browser with WebXR and Halliday's own interface run
in a simulator on the Mac's screen. Phase 2 started early: Halliday's own OpenVR runtime runs Windows
VR games under Wine (the OpenGL game and the Unity game, through GameHub), with frames through a captured
window, overlays, a Games app and Halliday over a running game. Nothing has run on the headset yet.
§7 gives the state of each milestone; [ROADMAP.md](ROADMAP.md) has the detail.*

## 1. Mission

Halliday is a free VR platform for macOS, starting with the PlayStation VR2 on Apple Silicon Macs.

- **Phase 1: a VR environment for the Mac.** Mac apps as floating windows, a VR video player, a browser
  for VR content sites, and as much of the Mac as possible usable from inside the headset.
- **Phase 2: PCVR games.** Windows VR games installed through CrossOver or GameHub run on the headset,
  with Halliday providing the missing VR runtime.

## 2. What is already known

These facts come from the Monado `psvr2`/`pssense` drivers and from
[GAVProject/gav-psvr2-player-mac](https://github.com/GAVProject/gav-psvr2-player-mac), which runs a PSVR2
on an M4 MacBook Air today.

| Area | Fact | Source |
|---|---|---|
| Connection | Sony's PC adapter (CFI-ZVP1) is required today. Plugged straight into a Thunderbolt port the headset speaks standard USB PD and **standard DisplayPort Alt Mode** (SVID 0xFF01, pin assignments C and D, prefers D: 2 DP lanes + USB 3), not VirtualLink, but stays off: it asks for **12 V** (sink caps 5 V 3 A + 12 V 1.25 A; rated 12 V 0.6 A) and the Mac's ports source 5 V only (its request carries Capability Mismatch). Measured 2026-11-17, [docs/research/direct-usb-c.md](research/direct-usb-c.md). | Halliday, Sony's manual |
| Display | macOS sees the headset as an ordinary 4000×2040 display at 90/120 Hz. Left half is the left eye. No kext, no root. | GAV |
| USB | VID `0x054C`, PID `0x0CDE`. Plain libusb works. **Needs a real USB 3 link**: at full speed the IMU endpoint disappears. | GAV, Monado |
| Head tracking | **The headset runs SLAM on board** and sends pose (position + quaternion) about 60 Hz on interface 3. IMU at 2000 Hz on interface 7 alt 1. The host only predicts and fuses. | Monado, GAV |
| Status | Proximity sensor, Fn button, IPD dial (59–72 mm) on the status stream. | Monado |
| Optics | Per-headset distortion calibration read by vendor request `0x8f`. Distortion and chromatic LUT exist. FOV is about 106°. Rolling scanout, top to bottom. | Monado, GAV |
| Cameras | Passthrough via vendor command `0x0B`, BC4 frames on interface 6. | PSVR2Toolkit, GAV |
| Eye tracking | Stream enabled by command `0x0C`. Valid data needs a per-user calibration blob (closed in PSVR2Toolkit). | GAV, Monado |
| Controllers | Sense controllers speak Bluetooth HID. Protocol, LED model and LED/camera sync are in Monado's `pssense` driver, with optical tracking by Halliday's own solver over the bottom cameras' stereo pair (Monado's constellation tracker isn't fed by its PS VR2 driver, and holds no calibration for these cameras). | Monado |
| Known limits | Full-persistence panel in DisplayPort mode (some motion blur). Headset haptics not yet reversed. | GAV, Monado |

**Consequence:** the hardware risk is mostly retired. The hard engineering is the compositor, the macOS
integration, controller tracking, and (in Phase 2) the Windows graphics bridge.

## 3. Architecture

### 3.1 Processes

```
┌────────────────────────────────── Halliday.app (Swift, AppKit) ─────────────────────────────┐
│                                                                                             │
│  Shell (Phase 1 UI)          Compositor (Metal)              Display output                 │
│  - window mirroring  ──────▶ - layers: quads, cylinders, ──▶ - fullscreen window on the     │
│  - video player              equirect, projection          headset's CGDirectDisplayID      │
│  - browser                   - distortion + chromatic      - display-link pacing            │
│  - launcher, settings        - pose prediction, late warp  - window sweeper                 │
│            ▲                          ▲                                                     │
│            │ input                    │ poses, timing                                       │
│  ┌─────────┴──────────────────────────┴──────────────┐                                      │
│  │  halliday-core (Rust staticlib, C ABI)            │◀── IPC (Phase 2) ── OpenXR clients    │
│  │  - headset USB: SLAM, IMU, status, calibration    │                                      │
│  │  - prediction / fusion                            │                                      │
│  │  - Sense controllers: HID, haptics, LED sync      │                                      │
│  │  - controller optical tracking                    │                                      │
│  └───────────────────────────────────────────────────┘                                      │
└─────────────────────────────────────────────────────────────────────────────────────────────┘
          Phase 2: libhalliday_openxr.dylib (Rust) loaded by apps ── IPC + IOSurface ──▶ compositor
```

### 3.2 Language split **(decision)**

- **Rust (`halliday-core`)**: everything that is protocol, math, threads and timing. It has no Apple UI
  dependencies, gets the strongest compiler feedback, and can be unit tested by replaying recorded data
  without hardware. Exposed to Swift as a C ABI through `cbindgen`. Candidate crates: `nusb` (pure-Rust USB
  with native IOKit backend; fall back to `rusb`/libusb if needed), `hidapi` (IOHIDManager on macOS),
  `glam`/`nalgebra`.
  As built (2026-11-10): `rusb` with vendored libusb (no Homebrew needed) and its own small math
  module; the C header `halliday_core.h` is written by hand, and a unit test checks it against
  `ffi.rs`.
- **Swift (`Halliday.app`)**: everything that touches Apple frameworks: Metal, AppKit, ScreenCaptureKit,
  AVFoundation, WebKit, CoreAudio, Accessibility. Swift is the only first-class way to use these APIs.
- **Rust (`halliday-openxr`, Phase 2)**: the OpenXR runtime library. xrizer (OpenVR→OpenXR) is also Rust,
  which helps in Phase 2.

The alternative is to port GAV's C core directly and keep C. It's faster for the first week, but it has
weaker feedback for LLM-driven work and more memory-safety risk in threaded USB code. The protocol is
small (GAV's whole core is about 760 lines), so a Rust rewrite with GAV as the reference is cheap.

### 3.3 Key design rules (lessons from GAV)

1. Pace frames from a display link bound to the **headset's** display. Never from the main monitor:
   a 60 Hz monitor causes doubled frames. GAV uses `CVDisplayLink`, which is deprecated since
   macOS 15; Halliday should use `NSScreen.displayLink(target:selector:)` on the headset's screen.
2. Predict poses to the measured present time plus half the scanout. Correct the rolling scanout per line
   using the gyro.
3. The headset window never becomes key. Keyboard focus and permission prompts stay on the Mac's own
   monitor. Stray windows get moved off the headset display (Accessibility API).
4. Every call that touches the USB device handle goes through one serial queue. Getters are lock-free
   or mutex-protected snapshots.
5. Handle USB replug and re-enumeration. Detect a full-speed link and tell the user to use a USB 3 port.
6. Cut audio over to the headset's USB audio output automatically, skipping its input-only devices.

### 3.4 Compositor

- Layer types: quad (windows, panels), cylinder (wide windows), equirect 180/360 (video, environments),
  projection (Phase 2 OpenXR apps).
- Each layer's texture comes from an `IOSurface`. Mirrored windows, video frames and, later, other
  processes' swapchains all reach the compositor zero-copy.
- One final pass per frame applies distortion, chromatic correction and rolling-shutter correction, as in
  GAV, but over the composited layers instead of a single video.
- Render target: 2×2000×2040 at 120 Hz, with 90 Hz as an option. Budget: the frame must finish in
  about 6 ms on an M-series base chip to leave room for app content. GAV measured 6 ms for its
  three-channel distortion pass on an M4 Air, so plan a cheaper path (one sample per channel from a
  precomputed mesh, or foveation by lens region) from the start.
- As built (2026-11-10): quad layers (windows, Halliday's panels, the cinema screen) and a projection
  layer for WebXR pages, composited by the scene shader with the 360°/180° video sphere and the
  environment; then one distortion pass through a mesh from W2. Window captures arrive as
  IOSurface-backed buffers and are copied into mipmapped textures. No cylinder layers yet.

## 4. Phase 1 features

### 4.1 Mac windows in VR

- **Capture:** ScreenCaptureKit `SCStream` per window gives IOSurface frames into compositor quads.
  Needs the Screen Recording permission.
- **Input:** a pointer ray (mouse delta first, controllers later) hit-tests the quad. Clicks, scrolls
  and drags are sent to the target window as synthesized `CGEvent`s at the mapped coordinates. Needs the
  Accessibility permission.
- **Keyboard:** the physical keyboard goes to the focused VR window. A virtual keyboard comes later.
- **(open)** Windows must sit on a real display to receive events and render. Options: keep them on the
  main monitor (simple, but the Mac's monitor shows the clutter), or create a virtual display for
  Halliday's windows (`CGVirtualDisplay` is private API). Prototype both early.
  **Decided (2026-11-09, ROADMAP W5 5.5):** windows in VR move onto an invisible `CGVirtualDisplay`
  (2880×1620 points, 120 Hz since 2026-11-10) and go back when Halliday quits.
- **As built:** each VR window has a ScreenCaptureKit stream of its own, plus one stream of the whole
  virtual display for menus and dialogs. Synthesized events sent to an app's process were ignored by
  inactive apps, so an event tap moves the real mouse to the matching point on the real window
  instead. A virtual keyboard exists (ROADMAP W11 B.10).
- **(open)** Performance of 4–8 simultaneous window streams at high resolution.

### 4.2 VR video player

Port GAV's player as Halliday's first app layer: 180/360 equirect, fisheye, flat 2D/3D screen, SBS/TB
detection from file names, YUV straight to Metal, hardware HEVC, resume positions. Credit GAV under MIT.

Built (ROADMAP W6): AVPlayer in native YUV, GAV's format rules in Rust, 360°/180°/fisheye and a
cinema screen, resume positions, subtitles and audio tracks, HDR tone mapping, MKV through ffmpeg
when it is installed. Audio to the headset waits for the hardware.

### 4.3 Browser and VR content sites

- A `WKWebView` panel, captured like any window, for ordinary browsing.
- **(open, important)** WebXR. WebKit on macOS doesn't offer WebXR for external headsets, and Chromium's
  WebXR uses OpenXR only on Windows. Realistic path: a "watch in VR" action that detects 180/360 video on
  the page (URL, `<video>` source, metadata) and hands it to the native player. Longer term: run Chromium
  against Halliday's OpenXR runtime (Phase 2 work), which would give real WebXR.
- **Decided (2026-11-09):** WebXR matters; it is workstream W9 in [ROADMAP.md](ROADMAP.md): Halliday's
  own WKWebView browser, "watch in VR" handoff to the native player, then a WebXR bridge (injected
  `navigator.xr` fed with Halliday's poses, page frames captured and reprojected), with a Chromium
  build on the OpenXR runtime as the fallback.
- **Built (2026-11-10):** the browser (tabs, several windows, history, bookmarks), "Watch in VR",
  and the bridge (poses, stamped frames with rotation and position reprojection, the pointer as an
  input source, WebXR Layers, WebGPU). The Chromium fallback has not been needed so far.

### 4.4 Shell

A home environment (GAV's procedural space panorama is a good default), launcher, window placement and
recenter, settings, and the headset's own functions: proximity auto-pause, Fn button, brightness, IPD
readout and passthrough.

- **Decided (2026-11-09):** the shell is Halliday's own interface, "Night Glass"
  ([ui.md](ui.md)): a dock, panels in an arc that can be dragged, quick settings, a file browser and
  video controls, all drawn by Halliday. Two things follow in [ROADMAP.md](ROADMAP.md) W12:
  production-level reliability and craft, and real environments (360° images, procedural places,
  then modeled 3D scenes, which need a rasterized mesh path next to today's ray-cast scene pass).
- **Built (2026-11-10):** the dock, a launcher for Halliday's apps and the Mac's, a home panel,
  quick and full settings, window layouts, the environments Dusk, Terrace, Focus and Grid plus
  360° images, and small apps of its own (Files, Photos, Notes, Clock, Music). The headset's own
  functions (proximity, Fn button, brightness, IPD readout, passthrough) are not used by the app yet.

## 5. Controllers

- **Step 1, input and 3DoF:** pair the Sense controllers over Bluetooth, read the HID reports (buttons,
  sticks, triggers, IMU), and add rumble and adaptive triggers. Port from Monado `pssense`.
  **(open)** Whether macOS pairs them and allows access to the HID reports is not tested yet; check
  this with the hardware at the start of the phase.
- **Step 2, 6DoF optical tracking:** LED sync with the headset cameras, blob detection in the
  controller-tracking camera modes, and pose solving against the LED model. Monado's constellation
  tracker was the plan; what is being built instead (ROADMAP W11 E.2) is smaller, because the two
  bottom cameras arrive as a rectified stereo pair and the IMU already gives the orientation: only
  the place, the heading and a small lean are solved. It works on recorded captures since
  2026-11-12; live tracking in the app is next. This is the largest open piece of engineering. Until it lands, Phase 1 works with a mouse or
  head-gaze pointer plus 3DoF controllers as laser pointers.

## 6. Phase 2: OpenXR and PCVR games

1. **Native OpenXR runtime:** `libhalliday_openxr.dylib` plus a manifest for the Khronos loader.
   - Session, swapchain and frame calls are forwarded over IPC to Halliday.app.
   - Swapchain images are IOSurface-backed and shared with the compositor.
   - Support `XR_KHR_metal_enable` and Vulkan through MoltenVK.
   - Test with Godot and with Unity/Unreal macOS builds.
2. **OpenVR apps:** run them through xrizer or OpenComposite on top of the Halliday runtime (for
   native macOS apps). Inside Wine, OpenComposite's Windows build: xrizer has no D3D11 path there
   (research, 2026-11-10: [research/wine-vr-bridge.md](research/wine-vr-bridge.md)).
3. **Windows games under Wine (CrossOver/GameHub):**
   - **Built first (W14, 2026-11-10):** Halliday's own OpenVR runtime, `vrclient_x64.dll`, loaded by
     the game's `openvr_api.dll` through `openvrpaths.vrpath` in the Wine prefix and talking to
     Halliday.app through a shared file (`core/halliday-bridge`). It answers OpenVR directly, so no
     OpenComposite or Windows OpenXR runtime is needed for OpenVR games; the first game
     draws with OpenGL, whose eye textures the DLL reads back into the shared memory. The
     second, a Unity game (Direct3D 11, SteamVR Input), runs too: the DLL answers every interface
     version Unity and its SteamVR plugin ask for, as C++ objects and C function tables, and reads
     D3D11 textures through D3D11 itself, so it works on GPTK. It also does what SteamVR's compositor does besides
     frames: overlays, the loading skybox, fades, quit and focus events, frame timing.
   - The earlier plan, still the one for OpenXR-native games: the game calls OpenVR, which
     OpenComposite (Windows build, inside Wine) turns into OpenXR calls.
   - The research (2026-11-10) favours a Windows-side OpenXR runtime DLL in the bottle over porting
     Proton's `wineopenxr`: it offers `XR_KHR_D3D11_enable` on DXMT and shares its swapchain images as
     Metal shared textures with Halliday.app. `wineopenxr` on DXVK + MoltenVK is the fallback.
   - **Getting the game's eye textures out** (was the biggest Phase 2 risk). Built (2026-11-11,
     W14.9, [research/zero-copy-frames.md](research/zero-copy-frames.md)): D3DMetal shares no
     textures, so the runtime presents both eyes to a window of its own (a swap chain on the game's
     device, or an OpenGL context sharing the game's) and Halliday captures that window with
     ScreenCaptureKit, each frame an IOSurface used without a copy. A frame costs the game's thread
     0.01–0.2 ms; the OpenGL game runs at 90 and 120 frames/s on a display driven at those rates. A copy
     through the shared file is the fallback. DXMT's shared textures (mach ports) remain a later,
     direct path for games on DXMT.
   - Games are set up from Halliday (the Games app, W14.8), and Halliday comes up over a running
     game with Esc (W14.10). Until the Sense controllers work, the mouse and keyboard drive two
     emulated Vive wands, hands included.

## 7. Roadmap

Milestones are ordered so that every step ends in something that can be demonstrated, and so that work
without the headset can continue in parallel.

| # | Milestone | Done when | Hardware? |
|---|---|---|---|
| M0 | **Bootstrap** ✅ | Repo, license, local checks (`make lint test smoke`; no hosted CI), Swift app linking the Rust core, GAV built and run in its preview mode as a reference | No |
| M1 | **Headset core** ✅ (on the headset since 2026-11-12; reference recordings still to take) | `halliday-core` reads SLAM, IMU, status and calibration. `halliday-probe` CLI prints live pose. Recorder writes streams to a file. Replay tests pass (`make test`). | Yes (record once, then replay) |
| M2 | **First light** 🟡 (2026-11-12: tracked, 120 Hz, lens correction right; open: the delay to the eyes and sharpness, docs/first-hardware-session.md §8) | Halliday.app finds the headset display, renders a test room with tracking at 120 Hz, distortion on, no doubled frames | Yes |
| M3 | **Compositor** 🟡 (built in the simulator, except cylinder layers; ROADMAP W4) | Multi-layer compositor (quad, cylinder, equirect), IOSurface inputs, frame timing stats, simulator mode in a window on the Mac's monitor | Mostly no |
| M4 | **Windows in VR** 🟡 (built and in daily use in the simulator, up to 8 windows; headset feel pending; ROADMAP W5, W12.A, W12.E) | Mirror and control 3+ Mac windows with mouse pointer and keyboard | Yes for feel |
| M5 | **Media** 🟡 (built in the simulator, plus a WebXR bridge; headset feel and audio pending; ROADMAP W6, W9, W10) | VR video player integrated. Browser panel with "watch in VR". | Yes for feel |
| M6 | **Controllers 3DoF** 🟡 (2026-11-12: paired, read, pointing and clicking in Halliday; open: haptics, two hands in games; ROADMAP W11.E) | Sense controllers paired, buttons and haptics work, laser pointer | Yes |
| M7 | **Controllers 6DoF** 🟡 (2026-11-12: the bottom cameras measured as a stereo pair, a controller's place solved from recorded spots, steady to under a millimeter; open: live in the app, the LED pulses in step, fusion with the IMU; ROADMAP W11 E.2) | Optical controller tracking good enough for pointing and grabbing | Yes |
| **—** | **Phase 1 release** | Usable daily VR desktop | |
| M8 | **OpenXR runtime** (not started; ROADMAP W8 is the spike) | A Godot OpenXR demo runs on the headset through Halliday | Yes |
| M9 | **OpenVR via xrizer** (not started) | A native OpenVR sample runs | Yes |
| M10 | **Wine bridge research** ✅ (ROADMAP W7, W14.9; [research/](research/)) | Written feasibility report on texture sharing through CrossOver/D3DMetal | No |
| M11 | **OpenVR games under Wine** 🟡 (built ahead of the plan, in the simulator; ROADMAP W14) | The OpenGL game and the Unity game play through Halliday's own `vrclient_x64.dll`: frames, overlays, skybox, fades, input; set up from the Games app | Yes for feel and latency |

## 8. Testing strategy

- **Record and replay:** M1 adds a recorder for the raw USB streams (SLAM, IMU, status, camera). Rust
  unit and integration tests replay the recordings, so tracking and prediction code gets checked by `make test`
  without a headset.
- **Simulator mode:** Halliday.app runs without the headset, rendering the SBS frame in a window and
  using the mouse for head look (GAV already does a version of this).
- **Timing telemetry:** per-frame stats (CPU/GPU time, pose to scanout latency, missed vsyncs), as in
  GAV's `[stat]` log line, from day one.
- **A Windows PC as a reference, when one is at hand:** compare behavior with Sony's PC app and PSVR2Toolkit when a protocol
  question comes up (controllers, haptics, eye tracking).

## 9. Repository layout (proposed)

As of 2026-11-11 everything below exists except separate ADR files (decisions are kept in this plan
and in ROADMAP.md); the recorder is part of `halliday-core`, and the OpenXR runtime is the crate
`core/halliday-openxr` rather than a folder of its own; `reference/` (other projects, for reading)
and `recordings/` are git-ignored.

```
halliday/
  core/            Rust workspace: halliday-core (device, tracking, game bridge), halliday-probe (CLI),
                   halliday-bridge (the shared file with games), halliday-openxr (OpenXR stub),
                   halliday-vrclient (the OpenVR runtime DLL for Windows games; a workspace of its own)
  app/             Swift: Halliday.app (compositor, display, shell, player, browser, games)
  tools/           recon and diagnostic tools
  docs/            this plan, protocol notes, decisions (ADRs)
  THIRD-PARTY.md   credits and license texts (Monado BSL-1.0, GAV MIT, PSVR2Toolkit MIT)
```

## 10. Licensing **(decision)**

- **Halliday itself: MIT.** It's compatible with everything we plan to reuse (Monado BSL-1.0, GAV MIT,
  PSVR2Toolkit MIT), allows free forking, and asks nothing of the maintainer.
- **Avoid copying GPL code**, such as PSVR2-controller-explorer, AetherVR or GPL-only parts of Monado.
  Reading it to learn the protocol is fine. Keep `THIRD-PARTY.md` in step with anything ported.
- **Never ship Sony's binaries or firmware.** Eye-tracking data derived from PSVR2Toolkit carries a
  non-commercial request; respect it.

## 11. Main risks

| Risk | Impact | Mitigation |
|---|---|---|
| macOS won't pair or expose the Sense controllers | No controllers | Test in the first hardware session. Fallbacks: other Bluetooth adapters, mouse/gaze pointer. |
| Window input mapping is fragile (Spaces, fullscreen apps, permissions) | Phase 1 feels bad | Prototype at M4 before building the polished shell |
| GPU budget at 2×2000×2040×120 Hz on base chips | Dropped frames | Cheap distortion path, 90 Hz option, per-layer resolution limits |
| No WebXR on macOS | VR sites don't work natively | "Watch in VR" handoff. Chromium on the Halliday runtime later. Built: Halliday's own WebXR bridge in its browser (ROADMAP W9). |
| Wine texture sharing impossible without CrossOver changes | Phase 2 blocked | Resolved for OpenVR games (2026-11-11): frames through a window captured by ScreenCaptureKit, a copy as fallback (W14.9) |
| Apple OS updates break private or undocumented behavior | Breakage | Prefer public APIs. Isolate any private API behind a feature flag. |
| Solo maintenance | Burnout | Permissive license, small modules, replay tests, docs for contributors |

## 12. Next actions

1. First hardware session: follow [first-hardware-session.md](first-hardware-session.md). Record
   streams, check controller pairing, and confirm the display modes.
2. Before then (no headset needed): start M3's simulator mode and the compositor skeleton, and the
   tracker (SLAM + IMU prediction) in Rust against synthetic data. Done (2026-11-08), and since then
   most of Phase 1 in the simulator (ROADMAP W4–W6, W9–W13).
3. Next without the headset (2026-11-10): bulk 7 in [ROADMAP.md](ROADMAP.md) (3D scene path and the
   lounge, W12 D.4–D.5; W7 research notes; W8 OpenXR spike), and the rows still open there: curved
   panels and the composition review (W12 C.7), the rest of motion and of the type and layout audit
   (C.4b/d/e, C.5), the dock, keyboard, notices and overlays in the placement model (E.2), the window
   in use coming forward (E.6), robustness (A.6), the capture badge (W11 A.13), pointer feel (B.5),
   cost with many windows (W5 5.2), real splat and volumetric viewers (W10), more small apps (W13.5).
4. Games (2026-11-11): hold `WaitGetPoses` for the previous frame's GPU work, as SteamVR does (a
   game that renders behind waits in its own queue: The Unity game's poses are 54 ms old at 120 Hz), more
   games through GameHub (D3D11 is the common case), and overlay input with a game whose menus
   take the pointer.
5. With the headset: the hardware session, audio to the headset, the Sense controllers (W11.E),
   comfort tuning of sizes and distances, HDR output, and the games' motion-to-photon latency.
