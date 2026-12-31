# USB-C external display (TB710FU, macOS 27.3 / 26C5035r)

Connect a DP Alt Mode cable or a USB-C dock with a DP-to-HDMI bridge. The
external head is a second IOMobileFramebufferLegacy service, not a copy of
the built-in panel. Select a mode in Displays. Check the monitor's OSD to
distinguish the wire timing from a scaled desktop size.

## Scope and observations

| Connection | Observation on P276MV in development builds |
| --- | --- |
| USB3 + DP dock (D/F) | Two HBR2 lanes; 3840×2160 at 30 Hz. Split scanout covered both halves. |
| USB-C to DP (C/E) | Four HBR3 lanes; 3840×2160 at 60 Hz and 2560×1440 at 120 Hz reported active by the driver and CoreGraphics. |
| USB-C to DP, 1920×1080 at 120 Hz | Enumerated by CoreGraphics. Mode switching exercised in host replay, not confirmed on the physical display. |

These are observations from the source branch, not hardware sign-off for
every revision of this patch or other monitor firmware. The direct P276MV
EDID lacks a QHD120 descriptor. Only its matching four-lane profile gets an
additional, non-preferred 497.75 MHz timing taken from the other input.
The original EDID and existing mode IDs stay intact.

The stream is RGB888 SST. DSC and FEC capabilities are reported, not enabled.
CTA VIC 118 is recognized but its 1188 MHz RGB timing exceeds even four HBR3
lanes. This driver does not offer 4K120 or take resources from the panel.

## Inspecting an active link

Run these read-only queries on the tablet before unplugging or changing modes:

```sh
sysctl -n kern.tb710fu_dp_receiver
sysctl -n kern.tb710fu_dp_status
sysctl -n kern.tb710fu_dp_power_log
```

Check HPD, trained lanes/rate and active timing together. Stage 4 is trained;
stage 5 has a programmed stream. Look for a latched desktop and advancing
frames, not just the initial black buffer. Compare underrun counts within
one stream. A new stream resets its baseline. A zero DMA error count alone
does not rule out an interface underrun.

The optional user tool uses only modes already published by CoreGraphics.
Build it on a Mac and copy the executable separately to the tablet:

```sh
clang -arch arm64 -O2 -framework CoreGraphics -framework CoreFoundation \
  tools/tb710fu-dp-mode.m -o dp-mode
```

Run `./dp-mode list` in a terminal on the tablet. For an unmirrored desktop
with exactly one active external display, `./dp-mode 2560x1440@120` previews
a unique matching physical mode. Type `y` and Return within eight seconds
to keep it for this login. Otherwise the tool tries to restore the previous
mode, provided the display and preview are still current. It will not reset
all displays after a hotplug or overwrite a later manual selection. This is
not a kernel watchdog; don't kill the process during a preview.

## Implementation and rollback

- The OTG worker routes AUX via WCD939x and trains the combo PHY. Extended
  DPCD is read only when advertised. Eligible direct links can fall back
  from HBR3 to HBR2. Published modes must fit the trained link, bridge and
  scanout buffer. A video-start downgrade cannot invalidate published modes.
- CTL4 uses LM4/5 and INTF0. Split output uses DMA4/5. Single-pixel dock
  modes prefer DMA2 when free, otherwise DMA4. SMMU slots 0–7 remain
  internal; 8–10 pin direct surfaces, 11 and 13 alternate staged frames,
  and 12 is for bars.
  A split output uses shared destination coordinates. Unplug drains the head
  before unmapping backing pages or gating the link clocks.
- SPI 83 is shared. TOP0 bits 24/25 are external underrun/vblank; bit 27
  is the internal panel. Only owned, enabled pending bits are acknowledged.
  Hotplug work runs outside the DP lock. Mode changes drain pending swaps and
  attempt to restore the previous timing if the new stream fails.
- Both framebuffer subclasses use the build's audited legacy slot layout.
  The second service registers at boot so WindowServer can enumerate it.
  `tb710fu-dp-always-reg=0` defers it until hotplug for diagnosis.
  Use `tb710fu-dp=0` or `tb710fu-dp-disable=1` to disable the DP worker and
  external framebuffer. No board boot arguments need changing by default.

## Reproduce and review

Run `python3 scripts/run-host-tests.py` from the repository root. The
`tb710fu_dp_ext` suite exercises the production controller, PHY, transfer
unit and scanout helpers against a host register model, including EDIDs,
polarity, training failures, split output, swap lifetime, stale hotplug,
stalled flushes, first-frame handling and clock-gated reads. Source checks
for the framebuffer ABI do not execute IOKit. The macOS native build audits
the compiled objects. With the pinned framework in `.work/UniXNU`, also run
`python3 scripts/check-gop-display-layout.py` to check the generated internal
display path, including the GPU fence before a direct flip. Only hardware
can confirm the panel and sink output.

For a hardware retest, boot without a cable, plug in each path, check both
halves of a desktop, change a supported timing, then unplug and reconnect.
Check the internal panel and USB on return. Disconnect if the display
flickers continuously.
