# Research: Windows VR games under Wine on macOS

*W7 research notes, 2026-11-10. Sources were read on that date; CrossOver, DXMT and MoltenVR move
fast, so check versions before acting on them. Tags: **(confirmed)** = read in source code or an
official page; **(inferred)** = my reading, not stated anywhere; **(unknown)** = not found.*

## Summary and verdict

- **The frames can be shared.** DXMT, the open-source D3D11-to-Metal layer that CrossOver ships,
  already creates D3D11 shared textures as Metal shared textures and publishes them as mach ports.
  DXVK + MoltenVK is the other open route, and the one Proton's design assumes. D3DMetal is
  closed, with no known way in.
- **Someone has done it.** MoltenVR (closed source, 2026) runs Half-Life: Alyx and Beat Saber from
  a Wine bottle on an Apple Silicon Mac, with DXMT, OpenComposite and its own OpenXR runtime, and
  streams the frames to a Quest.
- **Verdict: feasible for D3D11 games, not yet for D3D12.** Most promising path: a Windows-side
  OpenXR runtime DLL inside the bottle (`XR_KHR_D3D11_enable` on DXMT), whose swapchain images are
  Metal shared textures that Halliday.app opens. OpenVR games go through OpenComposite (Windows
  build) in the bottle. Proton's `wineopenxr` design (DXVK + MoltenVK) is the fallback.
- **Biggest unknown:** whether a native process can open DXMT's shared textures through public API.
  The first experiment below tests that in a day or two, with no headset.
- **Rough effort (inferred):** 1–2 weeks to show one frame from a test program, 2–3 months for a
  first real game playable on the headset, open-ended for broad compatibility.

## 1. How CrossOver and GameHub run Direct3D 11/12

CrossOver 26 (Wine 11.0, February 2026) offers four graphics backends per bottle: wined3d, DXVK,
D3DMetal and DXMT, plus "Auto", which takes a per-game backend from CodeWeavers' database and
falls back to wined3d **(confirmed:** [changelog](https://www.codeweavers.com/crossover/changelog),
[CrossOver 25 post](https://www.codeweavers.com/blog/mjohnson/2025/3/11/experience-next-level-gaming-on-mac-with-crossover-25),
[advanced settings](https://codeweavers.helpjuice.com/en_US/advanced-settings-in-crossover-mac-26)**)**.
Current CrossOver runs x86_64 Wine under Rosetta 2. An ARM64 build (with a custom FEX for x86
code) is in preview, and CrossOver 27 drops Intel Macs **(confirmed:**
[ARM64 preview](https://www.codeweavers.com/blog/mjohnson/2025/11/6/twist-our-arm64-heres-the-latest-crossover-preview),
[AppleInsider](https://appleinsider.com/articles/26/06/11/crossover-a-windows-to-mac-gaming-tool-goes-apple-silicon-only)**;**
I could not open the CodeWeavers blog pages directly, they return 403 to scripts, so this comes
from search summaries**)**. Apple ends general Rosetta support after macOS 27
([MacRumors](https://www.macrumors.com/2025/06/10/apple-to-phase-out-rosetta-2/)).

| Backend | What it is | APIs | Can a native process get the eye textures? |
|---|---|---|---|
| **DXMT** | Open source (LGPL 2.1, "Feifan He for CodeWeavers"), D3D11 → Metal. PE DLLs plus a unixlib `winemetal.so`. In CrossOver since 25.0; CrossOver 26.0 has v0.72, upstream is at v0.80 (April 2026). | D3D10/11 | **Probably yes.** See below. |
| **DXVK + MoltenVK** | DXVK forked for macOS by Gcenx, pinned to the 1.10.x branch ([DXVK-macOS](https://github.com/Gcenx/DXVK-macOS)), on MoltenVK. Wine's macOS Vulkan is MoltenVK through `VK_EXT_metal_surface` ([winemac.drv/vulkan.c](https://github.com/wine-mirror/wine/blob/master/dlls/winemac.drv/vulkan.c)). | D3D9/10/11 | **Yes, the Proton way.** DXVK exposes `IDXGIVkInteropDevice`, and MoltenVK has `VK_EXT_metal_objects`. |
| **D3DMetal** | Apple's closed layer from the Game Porting Toolkit; CrossOver 26 has 3.0. x86_64 only, "Restrictive" license; ships as `D3DMetal.framework` plus Wine PE/unix stubs ([MacPorts Portfile](https://github.com/macports/macports-ports/blob/master/devel/d3dmetal/Portfile)). | D3D11/12 | **Unknown.** No public interop, no docs on shared resources, nothing about VR ([GPTK page](https://developer.apple.com/games/game-porting-toolkit/)). |
| **wined3d** | Wine's own, on OpenGL or Vulkan. | D3D up to 11 | Not worth it: slowest path (inferred), no VR precedent. |

**DXMT shared textures (confirmed in source).** Since November 2025 (first release with it:
v0.72, inferred from commit dates), a D3D11 texture created with `D3D11_RESOURCE_MISC_SHARED`,
`_SHARED_NTHANDLE` or `_SHARED_KEYEDMUTEX` is allocated with `newSharedTextureWithDescriptor:`.
DXMT then takes a mach port from its `MTLSharedTextureHandle` (`createMachPort`, a private
selector; DXMT's comment: "implicitly add ref to underlying IOSurface") and registers it with the
bootstrap server under a unique name. The name travels in the D3DKMT resource's private data
(`SharedResourceData`), and importers call `bootstrap_look_up` and `newSharedTextureWithHandle:`
([d3d11_texture_device.cpp](https://github.com/3Shain/dxmt/blob/main/src/d3d11/d3d11_texture_device.cpp),
[winemetal_unix.c](https://github.com/3Shain/dxmt/blob/main/src/winemetal/unix/winemetal_unix.c)).
D3D11 fences and keyed mutexes use `MTLSharedEvent` the same way; keyed mutex landed in July 2026,
after v0.80, so it is in development builds only. This is cross-process sharing by design: a native
process in the same login session should be able to look up the same name **(inferred)**. Whether
it can turn the port into an `MTLTexture` or `IOSurface` without private API is **unknown**.
`IOSurfaceLookupFromMachPort` works only if the port is an IOSurface port.

**DXVK path (confirmed in source).** DXVK's interop interface hands out the `VkImage` of a D3D11
texture, the queue, and a lock on the submission queue (`IDXGIVkInteropDevice`; `dxvk_openxr.cpp`
loads `wineopenxr` for the Vulkan extension lists). DXVK-macOS 1.10.x has the interface up to
`IDXGIVkInteropDevice1` (with `CreateTexture2DFromVkImage`) and has `dxvk_openxr.cpp`, while current
`wineopenxr` asks for `IDXGIVkInteropDevice2` ([dxgi_interfaces.h](https://github.com/Gcenx/DXVK-macOS/blob/1.10.x/src/dxgi/dxgi_interfaces.h)).
MoltenVK supports `VK_EXT_metal_objects` and `VK_EXT_external_memory_metal`, so a `VkImage` can be
backed by, or export, an IOSurface/`MTLTexture`
([MoltenVK user guide](https://github.com/KhronosGroup/MoltenVK/blob/main/Docs/MoltenVK_Runtime_UserGuide.md)).
Whether CrossOver's bundled MoltenVK (1.2.10 in CrossOver 25; newer versions not listed) has every
piece needed is **unknown**. DXVK on MoltenVK is probably slower than DXMT on Macs **(inferred**: CodeWeavers
defaults some games to DXMT because they run better, and the fork is stuck on an old DXVK**)**.

**D3D12.** On a Mac, D3D12 means D3DMetal (vkd3d is also shipped, but nothing says it runs
real games on MoltenVK). With D3DMetal closed, D3D12-only VR games are blocked unless Apple or
CodeWeavers add interop **(inferred)**. Most PCVR titles also offer D3D11 (Unity, UE4, Source 2's
Alyx has D3D11 and Vulkan) **(inferred)**.

**GameHub.** GameSir announced GameHub for macOS in February 2026; an April 2026 beta was reported.
Press accounts disagree on its stack (Wine/GPTK vs Winlator), and nothing says how it does graphics
or VR ([AppleInsider](https://appleinsider.com/articles/26/02/17/mac-gamers-chasing-pc-hits-may-finally-have-an-answer-in-gamehub),
[Retro Handhelds](https://retrohandhelds.gg/gamehub-coming-to-macos-in-some-capacity/)). **Unknown**;
target CrossOver and plain Wine first.

## 2. How Proton bridges Windows OpenXR (`wineopenxr`)

All from [Proton `wineopenxr/`](https://github.com/ValveSoftware/Proton/tree/experimental_11.0/wineopenxr),
branch `experimental_11.0` **(confirmed)**:

- **Discovery.** Proton's Wine sets `HKLM\Software\Khronos\OpenXR\1\ActiveRuntime` (and the
  Wow6432Node key) to `C:\openxr\wineopenxr64.json`
  ([wine.inf.in](https://github.com/ValveSoftware/wine/blob/experimental_11.0/loader/wine.inf.in#L1545)),
  the location the Khronos loader reads on Windows ([loader spec](https://registry.khronos.org/OpenXR/specs/1.1/loader.html)).
- **Split.** A PE DLL (`openxr_loader.c`) with a unix side (`openxr.c`) that calls the native Linux
  OpenXR loader and runtime through `UNIX_CALL`.
- **Extension swap.** The game sees `XR_KHR_D3D11_enable` and `XR_KHR_D3D12_enable`; the native
  runtime gets `XR_KHR_vulkan_enable`. `XR_KHR_win32_convert_performance_counter_time` becomes
  `XR_KHR_convert_timespec_time` ([openxr.c#L25](https://github.com/ValveSoftware/Proton/blob/experimental_11.0/wineopenxr/openxr.c#L25)).
- **D3D11 session.** From the game's `ID3D11Device` it queries DXVK's `IDXGIVkInteropDevice2`,
  takes the `VkInstance`/`VkDevice`/queue, and creates a Vulkan session on the native runtime.
  Any other D3D11 is refused: "Only DXVK is supported." D3D12 needs vkd3d-proton's
  `ID3D12DXVKInteropDevice` ([openxr_loader.c#L557](https://github.com/ValveSoftware/Proton/blob/experimental_11.0/wineopenxr/openxr_loader.c#L557)).
- **Swapchains.** DXGI formats map to Vulkan formats; the runtime creates `VkImage`s and
  `wineopenxr` wraps each one as a D3D11 texture with `CreateTexture2DFromVkImage`. It
  transitions layouts on acquire/release, and locks DXVK's submission queue around runtime calls
  ([openxr_loader.c#L1276](https://github.com/ValveSoftware/Proton/blob/experimental_11.0/wineopenxr/openxr_loader.c#L1276),
  [#L1460](https://github.com/ValveSoftware/Proton/blob/experimental_11.0/wineopenxr/openxr_loader.c#L1460)).
- **Vulkan handles.** The unix side unwraps winevulkan's client handles into host handles, so it is
  tied to the internals of Proton's Wine (`vulkan_instance_from_handle(...)->host.instance`).
- **Limits.** 64-bit only until recently; 32-bit support came to Proton Experimental and needs
  `PROTON_USE_WOW64=1` ([MIXED](https://mixed-news.com/en/proton-experimental-early-32-bit-openxr-support-wow64-flag/)).
  Upstream Wine has no VR shim ([Wine bug 56145](https://list.winehq.org/mailman3/hyperkitty/list/wine-bugs@winehq.org/thread/M363NIIVBPETAV2VO4SAOCPNHWRSAWJT)).

**What a macOS port of this design needs (inferred):**

1. `wineopenxr` rebuilt against CrossOver's Wine (CodeWeavers publishes its Wine source) with the
   unix side installed into Wine's `lib/wine/x86_64-unix/`, as DXMT installs `winemetal.so`. That
   means writing into CrossOver.app or a custom Wine.
2. DXVK-macOS instead of DXMT or D3DMetal, plus an adapter for its older interop interface.
3. Halliday's native OpenXR runtime loaded **into the Wine process**: an x86_64 dylib under Rosetta
   today, arm64 later. It must speak `XR_KHR_vulkan_enable` on MoltenVK devices and back swapchain
   images with IOSurfaces via `VK_EXT_metal_objects`.
4. A Metal-only version would mean replacing `wineopenxr`'s D3D side with DXMT calls.
   `XR_KHR_metal_enable` exists (ratified in OpenXR 1.1.40,
   [release notes](https://github.com/KhronosGroup/OpenXR-SDK/releases/tag/release-1.1.40)), but
   nothing on the Wine side produces it. D3DMetal's internals are closed, so no port is possible there.

## 3. OpenVR inside Wine

**How games find a runtime (confirmed).** `openvr_api.dll` reads
`%LOCALAPPDATA%\openvr\openvrpaths.vrpath` (JSON, `"runtime": [dir, ...]`) or the `VR_OVERRIDE`
variable, then loads the runtime's `vrclient_x64.dll`
([vrpathregistry_public.cpp](https://github.com/ValveSoftware/openvr/blob/master/src/vrcore/vrpathregistry_public.cpp)).
No registry is involved for OpenVR. Proton rewrites that file in the prefix to point at its own
`C:\vrclient\`, passes the real Linux runtime path as `PROTON_VR_RUNTIME`
([proton#L357](https://github.com/ValveSoftware/Proton/blob/experimental_11.0/proton#L357),
[vrclient_main.c](https://github.com/ValveSoftware/Proton/blob/experimental_11.0/vrclient_x64/vrclient_main.c)),
and converts D3D11 eye textures to Vulkan through DXVK interop before handing them to the native
OpenVR runtime ([vrcompositor_manual.c](https://github.com/ValveSoftware/Proton/blob/experimental_11.0/vrclient_x64/vrcompositor_manual.c)).
OpenVR itself has macOS texture types (`TextureType_IOSurface`, `TextureType_Metal`,
[openvr.h#L135](https://github.com/ValveSoftware/openvr/blob/master/headers/openvr.h#L135)), but
SteamVR for macOS ended in 2020 ([9to5Mac](https://9to5mac.com/2020/05/01/valves-steamvr-ends-support-for-macos/)).

**xrizer** ([repo](https://github.com/Supreeeme/xrizer), active, Rust, GPLv3): OpenVR on OpenXR, built
as a native Linux `vrclient`. Its graphics backends are Vulkan and OpenGL only (`src/graphics_backends/`),
and its README documents only Linux. On Linux it serves Windows games through Proton's `vrclient`,
which has already turned D3D11 textures into Vulkan **(confirmed)**. Inside Wine as a Windows DLL
it would have no D3D11 backend, so it can't serve most games as-is **(confirmed by the source
tree; no Windows build found)**. A native macOS build would need a Proton-style `vrclient` bridge
ported to CrossOver's Wine, a large generated codebase **(inferred)**.

**OpenComposite** ([repo](https://gitlab.com/znixian/OpenOVR), GPLv3, active): has a Windows build
(`vrclient_x64.dll`), installs system-wide through the vrpath file or per game by replacing
`openvr_api.dll` **(confirmed**, README**)**. Its D3D11 backend copies the game's eye texture into
`XrSwapchainImageD3D11KHR` images with `CopySubresourceRegion`, so the runtime must offer
`XR_KHR_D3D11_enable`. It also has DX10/DX12/GL/Vulkan backends **(confirmed**,
[dx11compositor.cpp](https://gitlab.com/znixian/OpenOVR/-/blob/openxr/OpenOVR/Compositor/dx11compositor.cpp)**)**. It runs inside Wine today: MoltenVR uses it per game for
Half-Life: Alyx ([issue #11](https://github.com/MoltenVR/MoltenVR-Preview/issues/11)), and
GameNative keeps a fork "for Wine on Quest" that adds what Alyx needs
([GameNative/opencomposite](https://github.com/GameNative/opencomposite)) **(confirmed)**.
**Consequence for PLAN §6:** inside Wine, the OpenVR layer should be OpenComposite, not xrizer.
Like xrizer it is GPLv3, so it must stay a separate binary that Halliday never copies code from,
best downloaded unmodified by the user or the installer **(inferred** from the repo rule against
copying GPL code**)**.

## 4. Existing VR on macOS for Windows games

| Project | What happened | Source |
|---|---|---|
| **MoltenVR** (2026, closed source, paid after a 7-day trial) | Wine bottle (WhiskyWine/GPTK, or CrossOver/Whisky/Wineskin bottles) + DXMT (D3DMetal as fallback) + OpenComposite + its own OpenXR runtime "registered" in the bottle; H.264 to the ALVR client on a Quest, 72 fps. Verified: Half-Life: Alyx (via DXVK), Beat Saber, Iron Lung VR. 64-bit only so far ([#4](https://github.com/MoltenVR/MoltenVR-Preview/issues/4)). How frames leave Wine is not documented. | [README](https://github.com/MoltenVR/MoltenVR-Preview), [bottles guide](https://github.com/MoltenVR/MoltenVR-Preview/blob/main/docs/guides/bottles-and-dxmt.html) |
| SteamVR in CrossOver | "Limited functionality". Users report that `vrserver.exe` crashes with a headset attached and that it only runs on the old macOS beta branch with D3DMetal off. | [CodeWeavers DB](https://www.codeweavers.com/compatibility/crossover/steamvr) (page blocks scripts; from search summary) |
| ALVR server in CrossOver | "Installs, will not run" (tested on 26.3.0). | [CodeWeavers DB](https://www.codeweavers.com/compatibility/crossover/alvr-20141) (same caveat) |
| MetalXR (2023) | Claimed OpenComposite + OpenXR + Box64 for Quest headsets. Only an Xcode skeleton and adb binaries; no releases; inactive since July 2023. | [repo](https://github.com/CADIndie/MetalXR) |
| Whisky | Archived in May 2025; MoltenVR uses a community fork's Wine. | [repo](https://github.com/Whisky-App/Whisky) |
| CodeWeavers, 2015 | Experimented with Oculus DK2 support on Mac/Linux; nothing shipped. | [blog](https://www.codeweavers.com/about/blogs/aeikum/2015/5/29/codeweavers-experiments-with-oculus-support-for-mac-and-linux) |

MoltenVR matters most: it shows D3D11 VR games running under Wine on Apple Silicon at playable
rates, with frames reaching a native process. Its method is closed ("all rights reserved,
binaries only"), so Halliday must find its own way.

## 5. Feasibility

### Recommended path: in-bottle OpenXR runtime on DXMT

```
game ──OpenVR──► OpenComposite (PE) ──┐
game ──OpenXR (D3D11)─────────────────┴► halliday_openxr.dll (PE, ActiveRuntime in the bottle)
        swapchain = D3D11 textures with MISC_SHARED_NTHANDLE, made by DXMT on the game's device
        └─ Metal shared texture name + MTLSharedEvent ──IPC──► Halliday.app (native arm64)
        poses, frame timing, input ◄──── shared memory / socket ────┘
```

Why this one: no Halliday code runs inside the Rosetta process except a PE DLL, and nothing is
written into CrossOver.app. It survives CrossOver's ARM64 move (DXMT has an ARM64EC build file, and the ARM64 preview
ships ARM64 DXMT) and uses the
fastest open backend. The runtime logic can be shared with the native runtime of PLAN §6.1, with
the PE DLL as a thin forwarder **(inferred)**. Costs: an OpenXR surface with D3D11 swapchain
semantics in a Windows DLL (Rust can target `x86_64-pc-windows-gnu`); one extra GPU copy per eye
when OpenComposite is in the chain; and a dependency on DXMT's shared-resource format, which is
internal today. The clean fix is a small, stable interop call in
DXMT, the way DXVK added one for OpenVR. Ask upstream (CodeWeavers-sponsored, LGPL) early.

**Fallback:** port `wineopenxr` + DXVK-macOS + MoltenVK, with Halliday's runtime as an x86_64 dylib
in the Wine process and IOSurface-backed `VkImage`s. Proven on Linux, but slower graphics, a
custom Wine install, and code tied to winevulkan internals. **Last resort** for any backend,
D3DMetal included: GPU readback into shared memory. That is about 2.9 GB/s at 2×2000×2040 RGBA at
90 Hz, which unified memory may allow, with added latency **(inferred)**.

**Effort (inferred):** first frame from a test program 1–2 weeks; one Unity D3D11 OpenXR game plus
one OpenVR game through OpenComposite, tracked and playable, 2–3 months after W8's native runtime
exists; then per-game work (input profiles, extensions, 32-bit) for as long as Phase 2 lasts.

### Big unknowns

1. Can Halliday.app turn DXMT's bootstrap-registered mach port into an `MTLTexture`/`IOSurface`
   with public API (`IOSurfaceLookupFromMachPort`), or only via the private
   `-[MTLSharedTextureHandle initWithMachPort:]`?
2. Do CrossOver's Wine processes and Halliday.app share a bootstrap namespace (same Aqua session),
   and does it hold when Wine runs under Rosetta and Halliday natively?
3. Cross-process GPU sync: `MTLSharedEvent` from a translated process to a native one, and the
   latency of the whole path at 90/120 Hz.
4. Will DXMT accept a stable interop API, and will CrossOver ship it? Until then the shared-name
   format is internal and can change in any release.
5. D3DMetal: any shared-resource support at all? Until it has some, D3D12-only VR games are out.
6. Performance: DXMT under Rosetta rendering 2×2000×2040 at 90 Hz on base M-series chips.
7. Clock mapping: Wine's `QueryPerformanceCounter` on macOS vs Halliday's `CLOCK_UPTIME_RAW`, for
   predicted display times.
8. Game behavior: titles that insist on a running SteamVR (`vrmonitor`), Steam's "launch in VR"
   path, OpenComposite gaps, and Sense controller bindings (no OpenXR profile; map to Touch or Index).
9. 32-bit games (Proton only just added 32-bit OpenXR; MoltenVR has none).
10. The ARM64 CrossOver transition (FEX, ARM64EC DXMT) and Rosetta's end after macOS 27.
11. GameHub's stack, and whether it lets users add DLLs and registry keys to a bottle.

### Cheapest first experiment (retires unknowns 1 and 2)

No headset, no Halliday changes. Done when a native process shows the color drawn by a Wine
process, or the failure is pinned down.

1. In a CrossOver (or WhiskyWine) bottle with DXMT, run a tiny D3D11 program that creates a
   512×512 texture with `D3D11_RESOURCE_MISC_SHARED_NTHANDLE`, clears it to a known color, flushes,
   and prints the shared name. Read it from DXMT's log, or from the D3DKMT private data
   (`SharedResourceData.mach_port_name`).
2. A small native Swift tool calls `bootstrap_look_up` on that name and tries, in order:
   `IOSurfaceLookupFromMachPort`, then `newSharedTextureWithHandle:` on a handle built from the port
   (private API, only to learn what works). It reads back one pixel.
3. Then repeat with an `MTLSharedEvent` signaled per frame and measure the delay from Wine-side
   signal to native-side wait at 90 Hz.

If step 2 works with public API, the recommended path is open. If it needs private API, raise the
interop request with DXMT before building anything. If neither works, try the DXVK + MoltenVK
fallback with IOSurface-backed images next.

## 6. What the first test game showed (2026-11-10)

GameHub (GameSir, 0.8.613) and an OpenGL game installed through it. Read from the files,
without launching:

- **The OpenGL game is OpenGL on an early OpenVR (1.0.x).** The game's executable imports
  `OPENGL32.dll` and no Direct3D; its shaders are within what Apple's OpenGL compiles once
  translated; it uses the legacy controller API (no `IVRInput`).
- **GameHub runs it with wine-proton 11.0 and GPTK 3.0** (its per-game settings: compatibility
  layer `wine-proton_11.0`, graphics stack `gptk-3.0-3`, msync). Its Wine and containers are
  downloaded on first launch into `~/Library/Application Support/com.gamemac.www/wine-engine/`;
  the game's files stay in `~/GameHub/steamapps/common/<game>/`.
- **Consequence:** for OpenVR games the shortest path is Halliday's own `vrclient_x64.dll`
  (ROADMAP W14), not OpenComposite plus a Windows OpenXR runtime; and for an OpenGL game the frames
  come out with `glGetTexImage`, independent of DXMT or D3DMetal.
- **To check at first launch:** Proton builds carry their own `vrclient_x64` (forwarding to a Linux
  SteamVR); whether GameHub's Wine prefers it over the DLL `openvr_api.dll` loads by path, and
  whether GameHub's launcher rewrites `openvrpaths.vrpath` as Proton's script does.
