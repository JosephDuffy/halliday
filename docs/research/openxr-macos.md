# Research: an OpenXR runtime on macOS

*W8 spike notes, 2026-11-10. Done: a client loads Halliday's runtime through the real Khronos
loader (OpenXR SDK 1.1.65, built from `reference/openxr-sdk`).*

*Since 2026-11-12 the runtime is real (ROADMAP W15): sessions, Metal swapchains and the frame
loop, over the games' bridge. What follows is the spike as it was; "What comes next" is where the
plan changed: step 2 was skipped (the first session was a Metal one), step 4's first version is
the bridge's shared file, and the first real client is Klepton, not an engine.*

## Summary

- **A Halliday OpenXR runtime exists as a stub** (`core/halliday-openxr`, `libhalliday_openxr.dylib`).
  It does the loader's negotiation, creates and destroys instances, reports its properties ("Halliday"),
  one head-mounted system (the PS VR2: Sony's vendor id, two views of 2000 × 2040, orientation and
  position tracking), the primary stereo view configuration and opaque blending. `xrPollEvent`
  reports no events. The rest of the core API resolves to a function that answers
  `XR_ERROR_RUNTIME_FAILURE` (see "The loader calls every core function" below); extensions it
  doesn't have answer `XR_ERROR_FUNCTION_UNSUPPORTED`.
- **It works the way the loader drives it.** Unit tests (`cargo test -p halliday-openxr`) and a C
  program that opens the built library with `dlopen`, finds `xrNegotiateLoaderRuntimeInterface`,
  negotiates (interface 1, API 1.1) and creates an instance through the `xrGetInstanceProcAddr` it
  gets back. Both pass.
- **`make openxr`** puts the library and its manifest side by side in `build/openxr/`; an application
  is pointed at it with `XR_RUNTIME_JSON=build/openxr/halliday_openxr.json`.
- **Through the real loader.** `tools/fetch-reference.sh` clones and builds the Khronos OpenXR-SDK
  loader (needs `cmake`); `make openxr-check` builds `tools/openxr-check.c` against it and runs it
  with `XR_RUNTIME_JSON` pointing at Halliday: instance, properties, system, views, blend modes and
  `xrResultToString` succeed, `xrCreateSession` answers that it can't yet, and the instance is
  destroyed cleanly.

## What the loader showed

- **The loader calls every core function without checking.** When an instance is made it fills a
  dispatch table by asking the runtime for every core function, and its trampolines call through
  that table directly. The first version of the stub answered "unsupported" with a null pointer for
  `xrCreateSession`, and the client crashed in the loader. A runtime must resolve the whole core
  API (1.0 and, for API 1.1, `xrLocateSpaces`); the stub's unwritten ones share one function that
  returns `XR_ERROR_RUNTIME_FAILURE`, which takes no parameters (harmless under the C calling
  convention). A unit test checks `xrCreateSession` and `xrPollEvent` resolve.
- **On macOS the loader has no default place to find a runtime.** In `manifest_file.cpp`
  (`RuntimeManifestFile::FindManifestFiles`), Windows reads the registry and Linux searches the XDG
  config directories (`~/.config/openxr/1/active_runtime.json`, then `/etc/xdg`, then `/etc`); every
  other system, macOS included, only honors `XR_RUNTIME_JSON` and otherwise fails with "failed to
  determine active runtime file path for this environment" (checked by running the client without
  it). So there is no "active runtime" to install on a Mac: whatever starts an OpenXR application
  sets `XR_RUNTIME_JSON` for it. Halliday can do that for the applications and games it launches
  (and, in Phase 2, the Windows loader inside a CrossOver bottle reads the bottle's registry
  instead). Engines that ship their own copy of the loader behave the same way.

## What the runtime has to provide

From the OpenXR specification and the loader's runtime interface (the "OpenXR Loader Design" document
in the Khronos OpenXR-SDK):

- One exported function, `xrNegotiateLoaderRuntimeInterface(const XrNegotiateLoaderInfo*,
  XrNegotiateRuntimeRequest*)`. The loader passes the interface versions (1) and API versions it
  accepts; the runtime answers with its own and with its `xrGetInstanceProcAddr`. Everything else is
  reached through that function, including the instance-less ones (`xrCreateInstance`,
  `xrEnumerateInstanceExtensionProperties`, `xrEnumerateApiLayerProperties`).
- A manifest: `{"file_format_version": "1.0.0", "runtime": {"name": …, "library_path": …}}`, with
  the library path relative to the manifest or absolute.
- The C types come from `openxr-sys` (MIT/Apache-2.0, generated from the Khronos registry), so no
  struct layout or enum value is written by hand. The crate's loader types are at its top level
  (`openxr_sys::NegotiateLoaderInfo`); handles take their `NULL`, `from_raw` and `into_raw` from the
  `Handle` trait.

## What comes next, in order

1. ~~The Khronos loader on macOS~~ (done, above).
2. **Sessions without graphics first** (`XR_MND_headless`-style), to test the session state machine
   (`xrCreateSession`, `xrBeginSession`, `xrWaitFrame`, `xrBeginFrame`, `xrEndFrame`, events) against
   Halliday's head tracker, before any pixels.
3. **`XR_KHR_metal_enable`**: swapchains of IOSurface-backed Metal textures that Halliday.app opens,
   and `xrEndFrame` handing their ids and the pose they were rendered with to the compositor (the same
   reprojection the WebXR path uses). Then Vulkan through MoltenVK.
4. **IPC to Halliday.app**: the runtime lives in the application's process; Halliday.app owns the
   headset. Poses, frame timing and swapchain handoff over shared memory and mach ports.
5. **Real clients**: Godot and Unity/Unreal macOS builds (PLAN §6).

## How this connects to Phase 2

The Wine research (`wine-vr-bridge.md`) points to a Windows-side runtime DLL inside the CrossOver
bottle, sharing D3D11 swapchain images through DXMT's shared textures, and talking to Halliday.app.
The native runtime here and that DLL would share the protocol to Halliday.app (step 4), so the
native runtime comes first.

## Open questions

- How applications not started by Halliday find it, given that the macOS loader only reads
  `XR_RUNTIME_JSON`: a launch through Halliday, a `launchctl setenv` while Halliday runs (affects
  every app the user starts; to weigh), or upstreaming an XDG-style search for macOS to Khronos.
- The exact latency of the IPC path at 90/120 Hz.
