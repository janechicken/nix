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

## 1. Pending reboot & live checks (already committed + switched)

Reboot to activate the new DTB (`nh os switch .` is already done; kernel/DTB
activate on next boot), then verify:

### Camera Option A — `23fd9ff` (userspace PM8010 rails) + `5c31fdf` (skip cleanly on old DTB)
```bash
journalctl -u mahua-camera-pmic --no-pager      # expect: PM8010 at 0x08 on i2c-N, 3x enable + VSET readback
dmesg | grep -i ov08x40                          # expect NO 'chip-id -6' / 'chip-id mismatch'
ls /dev/v4l-subdev*                              # sensor subdev present after bind
wpctl status                                     # 'Video/Source' node shows for Discord
```
Notes from current (pre-reboot) boot: `mahua-camera-pmic` runs and programs the
rails, but `ov08x40 14-0036` still fails probe with `error reading chip-id
register: -6` (dummy regulators / sensor not answering) — confirm whether the
new DTB + reboot brings real pixels. If it does **not**, go to §2 Option B.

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

### Push
`git push origin main` when ready (was 1 unpushed `7b7a513`; 2 after this file).

---

## 2. Camera follow-ups (`yogabook`)

- **Option B — proper kernel driver (~40 min kernel rebuild), only if §1 confirms
  live `ovti,ov08x40` pixels:** a ~20-line patch to
  `drivers/mfd/qcom-pm8008.c` allowing `client->irq == 0` (regulator-only cell)
  + a `qcom,pm8010` compatible, plus a `pmic@8` DT node on `b94000.i2c` so
  Linux's regulator framework powers `LDO2/4/7` on demand instead of userspace
  `i2ctransfer` (`systemd.services.mahua-camera-pmic` in
  `hosts/yogabook/configuration.nix`). This also lets the sensor's own
  regulator API do the sequencing.
- **Aux IR / presence camera** (`st,vd55g0` on CSIPHY0 `phy@ace4000`,
  `cam_cc_mclk0_clk`, reset GPIO 109, `LDO1/3/4`): no mainline driver in
  7.4-rc3 (only `st-vd55g1`/`vd55g4`/`vd65g4`). `phy@ace4000` stays
  `status = "disabled"` in `dt/camera-soc-overlay.dts` until one exists.

---

## 3. Battery / Power optimizations (`yogabook`, not yet applied)

- **Lid-close suspend + shorter `hypridle` DPMS-off** (~2.5–3.5 W when closed):
  `HandleLidSwitch` is currently `"lock"` in `hosts/yogabook/configuration.nix`
  (`services.logind.settings.Login`, keeps the SoC awake at ~3.9 W) and hypridle
  DPMS-off is 600 s (`idleDpmsTimeout` default in `modules/hyprland-home.nix`).
  Switch to `HandleLidSwitch = "suspend"` (keep `HandleLidSwitchDocked =
  "ignore"`) + shorter DPMS-off (e.g. 180 s) — **needs user approval + `s2idle`
  soak testing**.
- **`tailscaled` offline retry loop** (~0.1–0.3 W + ~50–60 log lines/min): dials
  IPv6 DERP endpoints on IPv4-only networks (`NetInfo{... ipv6=false ...}`).
  Fix via `tailscale up`/`down`, disabling IPv6 DERP churn, or disabling
  autostart on `yogabook` (`modules/tailscale.nix`; currently enabled+active).
- **Safe kernel sysctls not yet added** (~0.1–0.2 W): `kernel.nmi_watchdog = 0`
  and `vm.dirty_writeback_centisecs = 1500` in `hosts/yogabook/configuration.nix`.
- **Upstream-blocked floor (~2.5 W):** `ath12k` WCN7850 runtime PM, PCIe/eDP PHY
  runtime PM, `fa3000`/`fa5000` QMP PHY `pm_runtime` refcount leak.

---

## 4. Crash diagnostics & stability (`yogabook`)

- **Hardware watchdog:** add `systemd.settings.Manager.RuntimeWatchdogUSec =
  "30s"` (`qcom_wdt`) + `panic=10` in `hosts/yogabook/configuration.nix` so silent
  hard hangs auto-reboot instead of sitting dead.
- **`ramoops`:** add a reserved-memory node in the DT overlay
  (`hosts/yogabook/dt/camera-soc-overlay.dts`) after verifying a free address in
  `/proc/iomem`, so pre-reset `dmesg` survives warm resets into
  `/sys/fs/pstore/`.
- **`s2idle` soak / faults:** investigate overnight `s2idle` stability
  (Dec 2 08:54 hard freeze 4 min after an 18 h `s2idle` resume & 35 s after
  launching `cue`) and the recurring `arm-smmu 15000000.iommu`
  `SID=0x420/0x1420/0x1460` xHCI context faults.

---

## 5. Housekeeping / optional

- **Per-generation GRUB DTB path:** `boot.loader.grub.extraFiles` in
  `hosts/yogabook/configuration.nix` overwrites one shared
  `/boot/dtbs/qcom/mahua-lenovo-yoga-slim7-14q8y11.dtb`, so GRUB rollbacks do
  not roll back the DTB overlays. Emit a per-generation DTB path in
  `extraPerEntryConfig`.
- **`gh auth login`** (or T3 Source Control credentials) if GitHub PR tools are
  wanted (currently "not logged into any GitHub hosts").
- **Optional secret rotation:** first ~18 chars of `openrouter_api_key`,
  `nanogpt_api_key`, and `refuseless_api_key` were echoed in an earlier
  subagent log (`secrets/secrets.yaml`, re-encrypt via `sops`).
- **Note (no action):** `crowllm/deepseek-ai/deepseek-v4.1-flash-1017` is
  intentionally pinned as-is (gateway strips `delta.reasoning_content`;
  `crowllm/deepseek-v4.1-flash-1017-thinking` streams thinking traces if ever
  desired).
