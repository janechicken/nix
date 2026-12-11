# Yogabook (`yogabook`) — Open TODOs / Session Handoff

State at time of writing (branch `main`):

- Unpushed commits ahead of `origin/main`: **1** before this file — `7b7a513`
  (`t3code: use X-SwitchMethod=restart so sd-switch restarts instead of stopping`).
  Committing this file makes it **2**.
- The four bring-up commits below are **already in `origin/main`** (verified with
  `git merge-base --is-ancestor`): `23fd9ff`, `54eb436`, `c496273`, `5c31fdf`.
  They are committed + switched but the running box has not been rebooted into
  the generation carrying the new DTB, so their live behavior is unconfirmed.

See `hosts/yogabook/BRINGUP.md` for the full architecture/invariants; this file
is only the *unfinished* work.

---

## 1. Pending reboot & live checks (committed, not yet switched)

Option B is implemented (`b7b171e`) but `nh os switch .` has **not** been run on
the laptop, so neither the patched `qcom-pm8008` nor the updated DTB is live.
Run `nh os switch .` and reboot, then verify:

### Camera Option B — in-kernel PM8010 regulators (patch `0015` + `pmic@8` in the overlay)
```bash
ls -l /sys/bus/i2c/drivers/pm8008/ | grep 0008   # PM8010 bound as an MFD
ls /sys/bus/platform/drivers/qcom-pm8008-regulator/
for r in l2 l4 l7; do
  d=$(dirname $(grep -l "vreg_cam_$r" /sys/class/regulator/*/name | head -1))
  printf '%s: %s uV, %s\n' "vreg_cam_$r" "$(cat "$d/microvolts")" "$(cat "$d/state")"
done                                             # 1104000 / 1800000 / 2800000, enabled
# LDO input rails must resolve to vreg_bob1_e0, not a dummy supply:
grep -E 'vreg_bob1_e0|vreg_cam_l[247]|dummy' /sys/kernel/debug/regulator/regulator_summary
dmesg | grep -iE 'pm8008|ov08x40'                # expect NO 'chip-id -6' / 'chip-id mismatch'
ls /dev/v4l-subdev*                              # sensor subdev present after bind
wpctl status                                     # 'Video/Source' node shows for Discord
```
Status: **pending `nh os switch .` + reboot to load patched `qcom-pm8008` and
updated DTB.** The rails are now DT regulators (`pmic@8` / `ldo2`/`ldo4`/`ldo7`
on `&i2c5`, supplies wired on `camera@10` at 7-bit `0x10`, per
`SCFG_FRONT_QRD.bin`'s 8-bit `0x20`), and `pmic@8` itself takes
`vdd-l1-l2`/`vdd-l3-l4`/`vdd-l7` from `vreg_bob1_e0` (`BUCK_BOOST1_B_E0` in
`CAMF_RES_QRD.bin`), so `systemd.services.mahua-camera-pmic`
and its `i2ctransfer` writes are gone — the only thing the old unit proved is
that the three LDOs make the sensor answer. If the sensor *still* fails probe after
the reboot, the remaining suspects are the regulator `-EPROBE_DEFER` ordering
(`dmesg | grep -i deferred`) and the PMIC's secondary address `0x09`.

### USB-C QMP PHY fix — `54eb436`
```bash
for d in 88e1000 fa3000 fa5000 fd5000 fde000; do
  printf '%s: ' $d; cat /sys/bus/platform/devices/$d.phy/power/control; done   # all must be 'on'
journalctl -k -b | grep -E "com_aux_clk status stuck|Host halt failed|Unable to handle"
```
Plug/unplug USB-C devices: zero `stuck at 'off'` / `Host halt failed` / `Oops`.

### SoundWire / WSA884x pin — `c496273`
```bash
grep . /sys/bus/platform/devices/6c80000.soundwire/power/{control,autosuspend_delay_ms,runtime_status}   # on / -1 / active
for a in 0 1; do grep . /sys/bus/soundwire/devices/sdw:1:0:0217:0204:00:$a/power/{control,autosuspend_delay_ms}; done
journalctl -k -b | grep -iE "swrm_wait_for_wr_fifo_avail|ASoC error \(-61\)|UNATTACHED"
```
Idle (well over 5 s) → play: must come back clean, no `-61`/`-ENODATA` dropouts.

### Camera privacy slider — `SW_CAMERA_LENS_COVER` on TLMM gpio99
```bash
# The gpio-keys input device is named after its DT node (no parent `label`):
for d in /sys/class/input/event*/device; do
  printf '%s: %s [sw %s]\n' "$(basename $(dirname $d))" "$(cat $d/name)" "$(cat $d/capabilities/sw 2>/dev/null)"
done                                             # expect name 'camera-privacy-switch', sw bit 9
evtest /dev/input/event<N>                        # slider closed -> state 1, open -> state 0
systemctl status mahua-camera-shutter
journalctl -b -u mahua-camera-shutter             # 'camera privacy shutter closed -> unbound <bus>-0010'
ls -l /sys/bus/i2c/devices/*-0010/driver          # absent while the slider is on, present when off
```
Status: **pending `nh os switch .` + reboot.** `dt/camera-soc-overlay.dts` now
carries `camera-privacy-switch` under `&{/}` (`gpio-keys`,
`linux,input-type = <EV_SW>`, `linux,code = <SW_CAMERA_LENS_COVER>`,
`gpios = <&tlmm 99 GPIO_ACTIVE_LOW>`, `debounce-interval = <20>`) with
`pinctrl-0 = <&cam_shutter_default>` (`gpio99`, `function = "gpio"`,
`drive-strength = <2>`, `bias-pull-down`, matching the live
`gpio99 : in high/low func0 2mA pull down`), so the *device* side of
`mahua-camera-shutter` exists once this DTB is live. Polarity is
`GPIO_ACTIVE_LOW` per `include/uapi/linux/input-event-codes.h` ("set = lens
covered"): pin LOW → bit 9 set → closed → `ov08x40` unbound. **Confirm it with
`evtest` on the real slider**; if the unit reports the inverse, flip that one
property to `GPIO_ACTIVE_HIGH` (do not invert `mahua-camera-shutter`).

### Push
`git push origin main` when ready (was 1 unpushed `7b7a513`; 2 after this file).

---

## 2. Camera follow-ups (`yogabook`)

- **Option B — implemented (patch `0015` + DT `pmic@8`), awaiting reboot.**
  `drivers/mfd/qcom-pm8008.c` now accepts an IRQ-less `qcom,pm8010` and
  instantiates only the `pm8008-regulator` cell, and
  `hosts/yogabook/dt/camera-soc-overlay.dts` describes `pmic@8` on `&i2c5`
  (`ldo2` 1104 mV / `ldo4` 1800 mV / `ldo7` 2800 mV, read/written through the
  PMIC's secondary I2C address `0x09`) with `dvdd`/`dovdd`/`avdd` wired on
  `camera@10` (7-bit `0x10`, matching `SCFG_FRONT_QRD.bin`'s 8-bit `0x20` and
  `qsh_camera_ov08x_2.json`'s `slave_config 16`), and the PMIC's own LDO inputs
  (`vdd-l1-l2`/`vdd-l3-l4`/`vdd-l7`) wired to `vreg_bob1_e0`, the
  `BUCK_BOOST1_B_E0` parent rail named by `CAMF_RES_QRD.bin`.
  `systemd.services.mahua-camera-pmic` is deleted. Nothing left to do here except
  the §1 reboot check.
- **Sensor bus moved to `cci1`/`i2c-bus@1` — `cci@ac16000` is now ENABLED.**
  The OV08X40 sits on `cci1` master 1 = TLMM `gpio235`/`gpio236` on the
  `asc_cci` function (`cci1_i2c1_default`/`cci1_i2c1_sleep`), the pin pair the
  vendor front-sensor blob actually drives. `cci1` also keeps an **enabled,
  empty** `i2c-bus@0` (`reg = <0>`, no pins — `gpio106` stays the
  `cam-pmic-en` hog and is never muxed to `cci_i2c_scl`).
  **`i2c-bus@0` is not optional and must never be `status = "disabled"`:**
  `drivers/i2c/busses/i2c-qcom-cci.c` only `init_completion()`s
  `master[N].irq_complete` for the `i2c-bus@N` children it finds
  (`cci_probe()`, line 724), while `cci_reset()` (lines 379/382)
  *unconditionally* `reinit_completion()`s and `wait_for_completion_timeout()`s
  on `cci->master[0].irq_complete` — the zeroed `devm_kzalloc_obj()` completion
  has `done == 0` and `task_list.prev == NULL`, so
  `__prepare_to_swait()`/`list_add_tail()` Oopses at address `0x0` inside probe.
  That was the whole of `bf4c16d`'s boot failure (`Tainted: [D]=DIE` NULL deref,
  RPMh `-110` AMC timeouts during `qcom_q6v5_pas`/`ucsi_glink`, CPU 0 RCU
  stalls); it was **not** the `asc_cci` pin choice and **not** a CAMP vote.
  `4db8b61` / generation 42 (`cci1` disabled, sensor on `cci0`/`i2c-bus@1` =
  `gpio103`/`gpio104`, clean for 1 h 38 m) stays the fallback if the new bus
  misbehaves. Verify the overlay before rebooting with `cpp` + `dtc -@` +
  `fdtoverlay` (see `BRINGUP.md` invariant 8): `cci@ac16000` must carry no
  `status`, both `i2c-bus@0` and `i2c-bus@1`, and `pinctrl-0` ->
  `cci1-i2c1-default-state` (`gpio235`/`gpio236`, `asc_cci`).
- **Aux IR / presence camera** (`st,vd55g0` on CSIPHY0 `phy@ace4000`,
  `cam_cc_mclk0_clk`, reset GPIO 109, `LDO1/3/4`): no mainline driver in
  7.4-rc3 (only `st-vd55g1`/`vd55g4`/`vd65g4`). `phy@ace4000` stays
  `status = "disabled"` in `dt/camera-soc-overlay.dts` until one exists.
- **Camera activity LED — GPIO index still unknown (open).** The front
  `ov08x40` is otherwise complete (CCI1 `i2c-bus@1`, PM8010 rails, CSIPHY4,
  MCLK4) and the privacy slider is wired, but the LED that lights while the
  sensor streams is not in the 8480 CAB resource blobs read so far:
  `qccamfrontsensor_extension8480/camf_res_qrd.bin` and
  `qccamauxsensor_extension8480/cami_res_qrd.bin` only name the shared
  `TLMMGPIO_V2 0x6A` = 106 enable and the per-sensor resets (239 / 109). It has
  to be dug out of the Lenovo ACPI tables (`DSDT0000.bin`: `\_SB.CAMF` /
  `\_SB.CAM1` `_DSM` GPIO entries, or the sensor's ACPI `_DSD`). Until then the
  LED stays uncontrolled; do not guess a pin — gpio96..100 are the camera
  MCLKs, gpio99 is the shutter, 106/239/109 are already claimed.

---

## 3. Battery / Power optimizations (`yogabook`)

- **Applied:** `kernel.nmi_watchdog = 0` + `vm.dirty_writeback_centisecs = 1500`,
  `tailscaled` autostart disabled (`wantedBy = lib.mkForce [ ]`, start manually
  on demand), `mahua-power-profile` dynamic AC/battery CPU/GPU caps (2.21 GHz
  CPU / 4 ms schedutil rate limit / 572 MHz GPU on battery; full clocks on AC),
  Brave managed Memory Saver policy (`/etc/brave/policies/managed/mahua-power.json`),
  and `hypridle` DPMS-off shortened from 600 s to 180 s
  (`idleDpmsTimeout = 180` in `hosts/yogabook/home.nix`).
- **Pending user approval — lid-close suspend** (~2.5–3.5 W when closed):
  `HandleLidSwitch` is currently `"lock"` in `hosts/yogabook/configuration.nix`
  (`services.logind.settings.Login`, keeps the SoC awake at ~3.9 W).
  Switch to `HandleLidSwitch = "suspend"` (keep `HandleLidSwitchDocked =
  "ignore"`) — **needs user approval + `s2idle` soak testing**.
- **Upstream-blocked floor (~2.5 W):** `ath12k` WCN7850 runtime PM, PCIe/eDP PHY
  runtime PM, `fa3000`/`fa5000` QMP PHY `pm_runtime` refcount leak.

---

## 4. Crash diagnostics & stability (`yogabook`)

- **Hardware watchdog:** add `systemd.settings.Manager.RuntimeWatchdogUSec =
  "30s"` (`qcom_wdt`) + `panic=10` in `hosts/yogabook/configuration.nix` so silent
  hard hangs auto-reboot instead of sitting dead.
- **`ramoops`:** **switched, pending reboot.**
  Activated 2026-12-09 as `system-49`
  (`2mp4yj3hhpc5r8vj41xx75pxd97b1byz`; GRUB staged
  `9lqjmj3m61cjy9n0cj7y39l2z9wycykj-mahua-lenovo-yoga-slim7-14q8y11.dtb` with
  the `ramoops@94000000` node). The running kernel is still the old one, so the
  reservation only takes effect after a reboot.
  `hosts/yogabook/dt/ramoops-overlay.dts` reserves 2 MiB `no-map` at
  `0x94000000` (inside the verified free `93f00000-a8efffff : System RAM`
  window, clear of every base-DTB reserved-memory cell) with
  `record`/`console`/`pmsg` zones of 256 KiB each, applied by a
  `mahua-ramoops` entry in `hardware.deviceTree.overlays`;
  `pkgs/linux-mahua` builds `PSTORE_RAM` + `PSTORE_CONSOLE` + `PSTORE_PMSG`, and
  `boot.kernelParams` carries `oops=panic panic=10` so an oops dumps and
  reboots instead of hanging (`oops=panic` is the real kernel parameter; the
  previous `panic_on_oops=1` was not a cmdline option and was ignored).
  `boot.consoleLogLevel = 7` so KERN_INFO suspend breadcrumbs reach
  `console [ramoops-1]` (`3` suppressed them: a level is printed only when it
  is `< consoleLogLevel`), and the same `boot.kernelParams` list carries
  `no_console_suspend` so `printk: Suspending console(s)` cannot mute
  `console [ramoops-1]` across the whole s2idle suspend/resume window in which
  the resets happen. Together the three (`oops=panic panic=10`,
  `consoleLogLevel = 7`, `no_console_suspend`) make pre-reset `dmesg` /
  `pm_debug_messages` survive into `/sys/fs/pstore/`.
  Verify with a plain `reboot` first — no crash needed — to confirm
  `console-ramoops-0` appears in `/sys/fs/pstore/` after the reset, i.e. that
  the `0x94000000` window really survives the UEFI firmware
  (`ls -l /sys/fs/pstore/`, `dmesg | grep -i ramoops`). Only then exercise an
  oops for `dmesg-ramoops-0`.
- **`s2idle` soak / faults:** investigate overnight `s2idle` stability
  (Dec 2 08:54 hard freeze 4 min after an 18 h `s2idle` resume & 35 s after
  launching `cue`) and the recurring `arm-smmu 15000000.iommu`
  `SID=0x420/0x1420/0x1460` xHCI context faults. SIDs are now **attributed**
  from the `iommus` phandles in `glymur.dtsi` plus the `pmic-glink`
  `connector@N` order in patch `0008`: `0x420` = `a000000.usb` (`usb_2`, right
  Type-C), `0x1420` = `a600000.usb` (`usb_0`, left Type-C), `0x1460` =
  `a800000.usb` (`usb_1`, right Type-C). **Mitigation (needs post-switch
  soak):** `a000000.usb` and `a800000.usb` were removed from the
  `power/control="auto"` udev whitelist in `hosts/yogabook/configuration.nix`
  (only `a200000.usb`/`a400000.usb` remain) — the `SID=0x420` fault plus the
  xHCI `Host System Error` behind it cascaded into the Dec 8 RPMH/GPU hangcheck
  and the Hyprland `glGetGraphicsResetStatus()` abort.

---

## 5. Housekeeping / optional

- ~~**Per-generation GRUB DTB path:**~~ **Done** — implemented via
  `boot.loader.grub.extraInstallCommands` running the inline
  `grub-versioned-dtb.py` in `hosts/yogabook/configuration.nix`: every NixOS
  generation gets its own `/boot/dtbs/<32-char-store-hash>-<dtb-basename>` and a
  matching `devicetree` line, so GRUB rollbacks roll the DTB back too. The old
  single shared `boot.loader.grub.extraFiles` +
  `extraPerEntryConfig` `/boot/dtbs/qcom/...` path is gone.
- **`gh auth login`** (or T3 Source Control credentials) if GitHub PR tools are
  wanted (currently "not logged into any GitHub hosts").
- **Optional secret rotation:** first ~18 chars of `openrouter_api_key`,
  `nanogpt_api_key`, and `refuseless_api_key` were echoed in an earlier
  subagent log (`secrets/secrets.yaml`, re-encrypt via `sops`).
- **Note (no action):** `crowllm/deepseek-ai/deepseek-v4.1-flash-1017` is
  intentionally pinned as-is (gateway strips `delta.reasoning_content`;
  `crowllm/deepseek-v4.1-flash-1017-thinking` streams thinking traces if ever
  desired).
