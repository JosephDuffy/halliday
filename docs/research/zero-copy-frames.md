# Research: game frames without the CPU copy (W14.9)

*Measured 2026-11-10/11 on the development Mac (M2 Pro, macOS 26), GameHub's Wine 11.0 with Apple's
GPTK 3.0-3 (D3DMetal). Prototypes: `core/halliday-vrclient/src/present.rs` (the runtime's research
mode, `HALLIDAY_PRESENT`), `halliday-probe game-host` (Halliday's side of the bridge without the
app), and two scratch tools that are not in the repo: a stand-alone Direct3D 11 / OpenGL test
program and a ScreenCaptureKit probe that stood in for Halliday's capture.*

## The problem

Today each eye's texture is read back to the CPU and copied into the bridge file. On the game's
render thread that costs **6.1–6.5 ms a frame for the Unity game** (D3DMetal's `Map` copies the texture
out itself, about 5.4 GB/s) and **~8.2 ms for the OpenGL game** (Apple's OpenGL makes `glGetTexImage`
wait for the frame). At 90 Hz a frame is 11.1 ms, so the copy alone eats over half of it.

## Verdict

**Present the frames to a window and let Halliday capture that window with ScreenCaptureKit.**
The runtime makes a borderless window and a swap chain on the game's own device, copies the eye
texture(s) into the back buffer on the GPU, writes the frame's number in an 8-row band above the
image, and presents. WindowServer composites the window on a virtual display that Halliday owns,
and ScreenCaptureKit hands Halliday each new frame as an IOSurface, which becomes a Metal texture
without a copy. Only public API on the Mac side, nothing installed into GameHub, the same path for
D3DMetal, DXMT and OpenGL.

| | Today (CPU copy) | Present and capture |
|---|---|---|
| The Unity game, 4030 × 2054, on the game's thread | 6.33–6.50 ms (`Map`) + 3.4 ms on copy threads | **0.035–0.044 ms** mean, ≤ 1.7 ms max after warm-up |
| vrtest, 2048 × 1024 | 2.6 ms | 0.046–0.18 ms |
| Test program, 4032 × 2054 | n/a | 24–60 µs median |
| OpenGL test, 4032 × 2054 | ~8.2 ms (the OpenGL game) | 2.0–2.6 ms (1.9 ms is `SwapBuffers`; can move off the game's thread) |
| Delay before Halliday has the frame | one frame (published by the copy thread) | 4.4–5.1 ms median, 6.2–6.5 ms p90 (D3D11 at 90 and 120 Hz) |
| Frames lost | none | 0.03–0.8 % (Halliday reprojects the previous one) |
| Pixels | exact | exact (1:1, colors unchanged) |

## What was tried

### A. D3DMetal shared resources: dead

D3DMetal 3.0 does not share textures. Its binary's own messages say so ("Unsupported API:
IDXGIResource::GetSharedHandle", "CreateSharedHandle, faking with passthrough", `OpenSharedResource*`
unsupported), it imports nothing for IOSurfaces or mach ports, and under GameHub's Wine a texture
created with `D3D11_RESOURCE_MISC_SHARED`, `SHARED | SHARED_NTHANDLE` or
`SHARED_KEYEDMUTEX | SHARED_NTHANDLE` returns `E_NOTIMPL` from `GetSharedHandle` and has no
`IDXGIResource1` (`E_NOINTERFACE`). There is no other public way to reach the Metal texture behind a
D3DMetal resource.

### B. Present and capture: works (recommended)

Stand-alone test program (D3D11, 4032 × 2054, frames numbered in the band, wall-clock time logged at
`Present` and at delivery):

- **Game's thread:** clear + copy + band + `Present`: 24–60 µs median, p99 ≤ 0.33 ms.
- **Delay `Present` → frame delivered** to the capturing process: 90 frames/s on a 120 Hz
  Retina virtual display: median 4.4–5.1 ms; on a 240 Hz virtual display: 90 frames/s median 5.1 ms
  (p90 6.5, p99 16.3), 120 frames/s median 5.0 ms (p90 6.4, p99 11.9).
- **Lost frames:** 0.3–0.8 %. A 120 frames/s game on a 120 Hz display lost 8–10 % (two presents
  in one refresh), so the display must run at 240 Hz and the capture's `minimumFrameInterval` be
  1/240 s.
- **Pixels:** a row of alternating single black and white pixels came through exact (256/256), and
  colors exactly as written (no color management in the way).
- **Covered by an opaque window** (as Halliday's backdrop covers its virtual display): still
  captured. **Not on any display:** ScreenCaptureKit can't capture it. **Larger than its display**
  (a 4032-point window on a 1920 × 1080 display): captured whole.
- **Cost elsewhere:** WindowServer 20 % of a core while compositing 4032 × 2054 at 90 Hz (2.8 % idle);
  the probe 5 % (it also read pixels on the CPU, which Halliday wouldn't).

In the runtime (`present.rs`), on the game's own device:

- **vrtest:** 90.3 frames/s, 0.046–0.18 ms mean on the game's thread, 99.4 % of frames captured,
  all exact.
- **The Unity game** (with Halliday, so the game got past its loading screen; frames also went through
  the bridge so Halliday showed the game): the swap chain is made on Unity's device without
  trouble; copy + band + `Present` **0.035–0.044 ms** mean per frame (≤ 1.7 ms max once warm; the
  first frame 30–40 ms to make the window), next to 6.33–6.50 ms of mapping in the same run; **5725
  of 5727 frames captured**, every one pixel-exact at 4030 × 2062. Ran at 60 frames/s, the rate of
  Halliday's preview display. The Unity game renders its loading screen at one size (2880 × 1468) and the
  game at another (4030 × 2054): the swap chain must follow (`ResizeBuffers`, `SetWindowPos`).
  ScreenCaptureKit stopped once ("no windows to capture") around that resize; capturing again found
  the window. Halliday must restart its capture whenever it stops.

Lessons for the build:

- **Not a tool window.** Wine on the Mac hides `WS_EX_TOOLWINDOW` windows while the game's app is
  inactive (observed: The Unity game's capture stopped, and a hidden swap chain can stall `Present`). A
  plain `WS_POPUP` with `WS_EX_NOACTIVATE` stayed visible.
- **Size in points.** Wine maps a Windows pixel to a Mac point. D3DMetal sizes its drawable from the
  swap chain, so on a Retina display a half-size window gives 1:1 pixels; Wine's OpenGL draws at
  the window's point size, so OpenGL needs a 1x display. A 1x virtual display with the window at
  full pixel size works for both (the window may extend past the display's edge).
- **Virtual displays:** a Retina 2880 × 1620 mode at 120 or 240 Hz applies; large 1x modes fell back
  to 1920 × 1080 (enough, see above); 240 Hz applies.
- **Frame numbers, not timing, tie a captured frame to its pose:** the band's 32 squares are read
  back exactly, so the runtime can write each frame's pose under its number in the bridge.
- One run under `game-host` showed `Present` not returning at frame 12; it did not happen again in
  about 5700 frames with Halliday. Keep a watchdog: if no frame is captured for a while, fall back
  to the CPU path.

### C. Native code inside the game's process: possible, not needed now

A PE DLL can run native (SysV) code through Wine's own `__wine_unix_call_dispatcher`, which
GameHub's Wine 11 exports from `ntdll`: a three-instruction native function placed in executable
memory, called through it with a one-entry function table, returned the expected value, and
`ntdll.so`'s Mach-O header was found in memory from the dispatcher's address (from there `dlopen`
and `dlsym` can be found, and Halliday's own x86_64 dylib loaded). Making Halliday's DLL a real Wine
builtin with a `.so` beside it would mean writing into GameHub's install (`WINEDLLPATH` is set by
GameHub to its GPTK folder), so that route is out. The dispatcher route uses a private Wine
interface that may change, and a mistake crashes the game. It doesn't help D3DMetal (no way to the
Metal texture), but it would allow true zero-copy for OpenGL (an IOSurface bound to a texture in the
game's own CGL context with `CGLTexImageIOSurface2D`) and native Metal or Vulkan interop later.

### D. DXMT: real zero-copy, if a game runs on it

GameHub offers DXMT (a "nightly" build) and DXVK as translation layers besides GPTK (named in
GameHub's app). DXMT creates D3D11 shared textures as Metal shared textures and registers their mach
port with the bootstrap server under a name kept in the resource's D3DKMT data
(`SharedResourceData`, see wine-vr-bridge.md). Tested on the Mac side: a Metal shared texture's
port opens with public API (`IOSurfaceLookupFromMachPort`, then `makeTexture(descriptor:iosurface:plane:)`)
and with the private `-[MTLSharedTextureHandle initWithMachPort:]` that DXMT itself uses. Not tested
with DXMT under GameHub: it isn't downloaded on this Mac. This would remove the window and
WindowServer from the path for DXMT games (lowest delay), with present-and-capture as the fallback.

### E. OpenGL (the OpenGL game)

The present path works for OpenGL too: a second context sharing the game's objects, made current on
the window to blit the eye texture and swap. Measured on the test program (4032 × 2054, 1x display):
2.0–2.6 ms on the game's thread, of which `SwapBuffers` is 1.9 ms (Wine's `flushBuffer`), the
context switches 0.02 ms, the blit and band 0.4 ms (with the 1-pixel test row); delay to delivery
8.6–9.8 ms median; pixels exact. Next step: the blit and swap on a runtime thread with its own
shared context and a fence, which leaves the game's thread about the flush (0.17 ms; to be measured).
Path C is the zero-copy alternative.

## Recommended path and build plan

1. **Halliday:** a virtual display for game frames (1x, 240 Hz), its position published in the
   bridge (format v5). `GameBridge` captures the runtime's window (by title and the game's pid)
   with ScreenCaptureKit (`minimumFrameInterval` 1/240, BGRA), wraps each frame's IOSurface as a
   Metal texture (`CVMetalTextureCache`, no copy), reads the frame number from the band and takes
   that frame's pose and bounds from the bridge; restarts the capture when it stops; keeps the
   window out of the Mac-windows picker and layouts.
2. **Runtime (D3D11):** `present.rs` made production: the window thread, the swap chain on the game's
   device, formats (8-bit, sRGB, float), multisample resolve, separate or shared eye textures and
   their bounds, size changes, the frame number band, a ring of recent frames' poses in the bridge.
   Falls back to the CPU copy when the swap chain can't be made, `Present` fails, or Halliday
   hasn't captured a frame for a second.
3. **Runtime (OpenGL):** the same window with a shared context on a runtime thread.
4. **Measure in Halliday:** motion to photon on the headset path, 90 and 120 Hz, WindowServer's
   load, the Unity game and the OpenGL game at 90 frames/s.
5. **Later:** DXMT shared textures as a direct path when a game runs on DXMT; native helper (C) for
   OpenGL zero-copy if the window path's delay or `SwapBuffers` cost matter.

Risks: ScreenCaptureKit's behaviour (stops, 0.3 % lost frames, its delay); WindowServer's cost; the
frames window must stay visible to macOS (never a tool window, never minimized); macOS shows its
screen-recording indicator (Halliday already captures Mac windows); a hidden window can stall
`Present` (watchdog).

## Built (2026-11-11)

The plan above, steps 1 to 3, is built: `present.rs` (both APIs, the fallback to the copy),
`GameFrames.swift` and `GameBridge` (the display, the capture), bridge format v5. Two things
changed on the way: the OpenGL blit, not `SwapBuffers`, was the cost in a real game (Apple's
OpenGL makes a context reading a texture another context drew wait for that drawing on the GPU:
about 7 ms for the OpenGL game), so the window's context lives on its own thread and the game's thread
only flushes (0.016 ms); and the Unity game changes its eye size often (Unity's adaptive quality), so
the window, the swap chain and the capture follow it. Measured on the game's thread at 60 Hz:
vrtest 0.03–0.08 ms, the Unity game 0.2–0.25 ms, the OpenGL game 0.016 ms; the capture missed 0–6 frames in
600. The research mode (`HALLIDAY_PRESENT`) is gone; `--copy-frames` in Halliday turns the window
path off.

## How to repeat

- Halliday's side without the app: `cd core && cargo run --release -p halliday-probe -- game-host
  -s 60 --eye 2015x2054 --hz 90` (games paced as by Halliday, still head and controllers; the Unity game
  doesn't get past its loading screen with it).
- (Before it was built) the research mode: `HALLIDAY_PRESENT=X,Y` in the game's environment put the window at (X, Y)
  (Windows coordinates, which are the Mac's global points); `HALLIDAY_PRESENT_ALSO=1` to also
  send frames through the bridge. The runtime's log reports the swap chain, size changes and the
  cost every 600 frames.

## Measured at the headset's rates (2026-11-11)

`--test-headset HZ` drives an invisible 4000 × 2040 display as the headset (both eyes, the lens
warp), paced by a timer at HZ: a display link on a virtual display stays at 60 Hz, and macOS
refreshes such a display at 60 Hz whatever its mode, so the timer sets the pace and presents don't
wait for the display. Everything else is the real path: Halliday publishes poses and paces the
game at HZ, the game presents to its window, Halliday captures it. Each head pose Halliday
publishes now carries a stamp that comes back with the frame drawn from it, so Halliday logs how
old a frame's pose is when the frame reaches the eyes ("pose to eyes": publication to the display
frame's target time, scanout lookahead included). Steady state, after loading:

| | Game frames/s | Game's thread a frame | Capture lost | Pose to eyes, median (95 %) | Halliday's GPU a frame |
|---|---|---|---|---|---|
| The OpenGL game, 90 Hz | 90.0 | 0.012 ms | 0–4 in 600 | 37.5 ms (37.5) | 5.5 ms |
| The OpenGL game, 120 Hz | 120.0 | 0.011 ms | 0–10 in 600 | 29.2 ms (29.2) | 2.9 ms |
| The Unity game (Direct3D 11), 90 Hz | 89.3–90.0 | 0.21 ms | 0 in 600 | 37.5 ms (37.5–48.6) | 2.4 ms |
| The Unity game, 120 Hz | 103–104 | 0.19 ms | 0 in 600 | 54.1 ms (54.2) | 4.4 ms |
| vrtest (Direct3D 11, trivial), 120 Hz | 120.0 | 0.11–0.15 ms | 0–33 in 600 | 20.8 ms (29.2) | 5–6 ms |

Halliday's own work on its main thread: 0.3–0.5 ms a frame.

What it says:
- **The window path keeps up at 90 and 120 Hz**: nothing is left on the game's thread, and the
  capture loses almost nothing. The OpenGL game and the Unity game run at the display's rate at 90 Hz.
- **The Unity game doesn't reach 120** (104 frames/s): its own rendering (at 1.4× the size asked for) is
  the limit, not the frame path. Its pose is old (54 ms, five display frames and the lookahead):
  Unity runs frames ahead while its GPU is behind, so frames wait in the queue. SteamVR prevents
  that by holding `WaitGetPoses` until the previous frame's GPU work is done; the runtime could do
  the same (a Direct3D 11 event query per frame). At 90 Hz it keeps up and the age is 37.5 ms.
- **Frames that arrive at the boundary**: vrtest's frames arrive about a display frame after the
  pose, right at Halliday's next frame, so a quarter of them land just after it and are replaced by
  the next one before being shown (94 of 120 a second shown: judder). Real games take longer, so
  their frames land mid-frame and almost none are replaced (the OpenGL game 0–4, the Unity game 0–14 in 600).
  Worth watching on the headset: a game whose frames take about one display frame to arrive
  would show it.
- 37.5 ms at 90 Hz is two display frames for the game and the capture, one for Halliday, and the
  lookahead; reprojection makes up the head's turn in that time. Still to do on the headset:
  motion to photon including tracking, and whether the real display link adds anything.

## Waiting for the GPU in WaitGetPoses (2026-11-11)

Built in the runtime (`d3d11.rs`, pacing): a Direct3D 11 frame's last submit ends an event query
on the game's device, and the next `WaitGetPoses` waits until the GPU has passed it (at most three
display frames) before waiting for Halliday's next display frame and reading the pose, as
SteamVR's does. `HALLIDAY_GPU_WAIT=0` turns it off. Measured at 120 Hz (`--test-headset 120`),
alternating on and off, steady state:

| | Game frames/s | Pose to eyes, median (95 %) | Waited a frame |
|---|---|---|---|
| The Unity game, off | 100–103 | 54.1 ms (54.2–62.5) | — |
| The Unity game, on | 89–92 | **37.5 ms** (45.8) | 8.2–8.3 ms |
| The Unreal game (Unreal 4, Direct3D 11), off | 49–60 | 54.1 ms (62.5–70.8) | — |
| The Unreal game, on | 58–60 | **45.8 ms** (45.9–54.1) | 11.3 ms |

A game whose GPU is behind no longer queues frames drawn from old poses: a third less for the
Unity game. The cost is the GPU idling while the game's CPU prepares the next frame (the Unity game draws about
12 % fewer frames); Halliday reprojects every display frame from the newest pose, so the age of
the pose is worth more than the extra frames. A game at its GPU's limit (the Unreal game, about 60) loses
nothing. With the Mac's GPU shared by other apps (a first set of runs the same day, the games at
60), the medians were the same on and off and the wait only trimmed the 95th percentile. Possible
next step: SteamVR's "running start", releasing the game a little before the display frame instead
of after it, to win back some of the frames.
