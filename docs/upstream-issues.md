# Upstream issues

Bugs and gaps found in projects Halliday builds on, to report or fix upstream. Each entry says
what, where, how we found it, and what Halliday does meanwhile.

## Open

### 1. PS VR2 fallback lens calibration collapses the image (Monado, GAV)

- **Where:** Monado `src/xrt/drivers/psvr2/psvr2.c`, `psvr2_setup_distortion_and_fovs`: when the
  headset's calibration block has `version_unk < 4`, the code zeroes all 8 parameters and only sets
  the x offsets (`[0] = -0.09919293`, `[2] = 0.09919293`). Entries 4–7 are the lens rotation as
  (cos, sin) pairs, so they stay at cos = sin = 0. GAV PSVR2 Player copies the same logic in
  `player/cpsvr2.c`, `psvr2_get_distortion_calibration`.
- **Effect:** `psvr2_compute_distortion_asymmetric` multiplies by those terms, so every panel pixel
  maps to the optical center `(cx, cy)`: the image is a single smeared color. It only affects
  headsets with an old calibration block, which may be why nobody noticed.
- **How found:** 2026-11-09, generating reference values from Monado's C function for Halliday's
  Rust port (W2). With the fallback calibration, all 289 sample points per eye returned
  `(0.660378814, 0.5)` for the left eye.
- **Fix:** set the rotation to identity in the fallback: `[4] = 1.0` (cos left), `[6] = 1.0`
  (cos right), sines stay 0. Halliday does this in `DistortionCalibration::FALLBACK`
  (`core/halliday-core/src/psvr2/protocol.rs`).
- **To do:**
  - [ ] Confirm whether real headsets ever report a block version < 4 (the first hardware session
        logs it: `halliday-probe info`).
  - [ ] Open a merge request on Monado's GitLab (freedesktop.org) with the one-line fix and a
        short explanation.
  - [ ] Open an issue or PR on GAVProject/gav-psvr2-player-mac pointing to the same fix.
