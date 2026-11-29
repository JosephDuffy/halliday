# The PS VR2 straight into a Mac's USB-C port

Measured 2026-11-17 on the M2 Pro (Mac14,9): the headset's own cable in Thunderbolt port 3, nothing
else between. The PD controller's registers were read with `direct-usb-c/hpmdump.c` (read only: no
write, no command; AppleHPMLib as in Asahi's macvdmtool, `reference/macvdmtool`; needs root:
`sudo hpmdump 2 0`, RID 2 being port 3's controller, a CD3217 "ACE2"). The registers used below: `direct-usb-c/port3.txt`.
Without root, `ioreg -l -r -n Port-USB-C@3` already shows the partner's identity and transports.

## What the headset says

| Register | Value | Meaning |
|---|---|---|
| 0x48 RX identity (SOP) | ID header 0x6C60054C, product 0x0CDE0102, AMA VDO 0x11200039 | Sony, the headset's USB PID; an Alternate Mode Adapter with a captive plug; needs VBUS and VCONN; USB 3.2 Gen 1 |
| 0x31 RX sink caps | 0x1401912C, 0x0003C07D | 5 V 3 A ("higher capability": wants more), **12 V 1.25 A** |
| 0x32 TX source caps | 0x3E01912C | the Mac offers 5 V 3 A only |
| 0x35 active RDO | 0x1784B12C | object 1 (5 V), 3 A, **Capability Mismatch** set |
| 0x58 DP SID status | active; status from headset 0x1A; configure 0x0806; mode VDO 0x0C05 | DP Alt Mode entered with SVID 0xFF01; UFP_D connected, enabled, prefers multi-function, **HPD low**; the Mac chose pin assignment D; the headset offers C and D |
| ioreg | `TransportsActive = (CC)`, DisplayPort `MaxLaneCount = 2`, USB 2/3 inactive | nothing behind the PD chip is running |

So the handshakes all happen; the headset just doesn't boot on 5 V. It is standard DP Alt Mode, not
VirtualLink (GAV's README and iVRy said VirtualLink; the measurement says otherwise).

## Power

Sony's manuals: the headset is rated 12 V 0.6 A (7.2 W); the PC adapter's brick gives 5.1 V 2.8 A, so
the adapter boosts 5 V to 12 V itself. A Mac port gives 5 V 3 A (15 W): enough energy, wrong voltage.
The port's power path sources 5 V only; advertising 12 V by writing the controller's source caps
must never be tried (nothing would switch 12 V to the port, or the wrong rail would be).

## Ways forward

- **An inline interposer powered by the Mac** (no brick): sink 5 V 3 A from the Mac, boost to 12 V for
  the headset (about 8 W in at 90 %), be the headset's PD source and DP Alt Mode DFP, appear to the
  Mac as a DP Alt Mode UFP with pin assignment D, relay HPD (DP Attention), pass the four
  SuperSpeed pairs, SBU (AUX) and D+/D- straight through. Open hardware close to this:
  Swyter's psdaptwor (RP2040 + FUSB302B, 12 V jack, "non-functional, for now"):
  https://github.com/Swyter/psdaptwor. Dual-port PD controllers made for pass-through docks
  (TI TPS65988 and the like) are the other route.
- **Bandwidth to check first:** pin assignment D is 2 lanes. At HBR3 that is 12.96 Gbit/s; 4000×2040
  at 90 or 120 Hz needs about 18 to 24 Gbit/s, so DSC is required (or pin assignment C's 4 lanes,
  which leave only USB 2 wires, where the headset falls to full speed and loses the IMU). Read
  whether macOS uses DSC with the headset through the adapter today before building anything.
- Reports elsewhere: works direct on RTX 20 VirtualLink ports and RX 6000 USB-C (both give 12 V);
  failed on a Framework 16 for power. No Apple Silicon report before this one.
