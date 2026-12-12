# Lenovo Yoga Slim 7 14Q8Y11 (83QR) — Snapdragon X2 Plus (Mahua / X2P-42-100), aarch64.
#
# Hardware verified on Linux 7.4.0-rc3 (pkgs.linuxPackages_mahua):
#   - 6-core Snapdragon X2 Plus @ EL2 with KVM VHE
#   - Adreno X2-45 GPU (915 MHz) + Samsung ATNA40CT03-0 14.0" 1920x1200@60Hz AMOLED eDP
#   - WCN7850 WiFi 7 (wlan0) + Bluetooth (hci0)
#   - QTEC0001 keyboard (i2c0), ELAN06FA touchpad (i2c0), GXPT7936 touchscreen (i2c8)
#   - Samsung NVMe on PCIe5, ADSP/CDSP/SOCCP remoteprocs, QTEE, Battery, 3x USB-C UCSI
#
# Lenovo 83QR firmware blobs (ADSP/CDSP/GPU/WCN7850 BT NV) are vendored in
# hosts/yogabook/firmware/ and wired declaratively through hardware.firmware, so a
# fresh install has every blob in /lib/firmware. /var/lib/mahua-firmware is kept as
# an optional override path for testing new blobs without a rebuild.

{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  # Per-generation hashed DTB loader; see boot.loader.grub.extraInstallCommands.
  grubVersionedDtb = pkgs.writeText "grub-versioned-dtb.py" ''
    #!/usr/bin/env python3
    """Stage one hashed board DTB per NixOS generation and point GRUB at it.

    NixOS's install-grub.pl ignores hardware.deviceTree.name, and GRUB has no
    way to know which generation a shared /boot/dtbs/... file belongs to.  This
    post-install step copies each generation's own DTB to
    <boot>/dtbs/<store-hash>-<basename> and emits a matching per-entry
    `devicetree` line right after the `initrd` line, so rebuilding never
    overwrites the DTB a previously installed generation boots with.

    Usage: grub-versioned-dtb.py [BOOT_DIR] DTB_NAME
           BOOT_DIR=... grub-versioned-dtb.py DTB_NAME

    BOOT_DIR defaults to /boot (overridable via the BOOT_DIR environment
    variable, which wins over the positional argument, for testing).  When
    BOOT_DIR is set, pass exactly one positional argument -- the DTB name --
    since the first positional is then always taken as DTB_NAME, never as
    BOOT_DIR.
    """

    import os
    import re
    import shutil
    import sys

    STORE_HASH_RE = re.compile(r"^/nix/store/([0-9a-z]{32})-")
    HASHED_DTB_RE = re.compile(r"^[0-9a-z]{32}-.*\.dtb$")
    MENUENTRY_RE = re.compile(r"^\s*menuentry\s")
    SUBMENU_RE = re.compile(r"^\s*submenu\s")
    LINUX_RE = re.compile(r"^\s*linux\s+(\S+)\s+(.*)$")
    INIT_RE = re.compile(r"init=/nix/store/([^/\s]+)/init(?:\s|$)")
    DEVICETREE_RE = re.compile(r"^\s*devicetree\b")


    def die(msg):
        sys.stderr.write("grub-versioned-dtb: error: " + msg + "\n")
        sys.exit(1)


    def note(msg):
        sys.stdout.write("grub-versioned-dtb: " + msg + "\n")


    def find_menuentries(lines):
        """Return [(start, end)] inclusive line ranges of menuentry blocks.

        Works for top-level entries and for entries nested in a `submenu`, and
        ignores every other block (if/else/fi, functions, ...).
        """
        entries = []
        stack = []
        for i, line in enumerate(lines):
            stripped = line.strip()
            if stripped.endswith("{") and (MENUENTRY_RE.match(line) or SUBMENU_RE.match(line)):
                stack.append([bool(MENUENTRY_RE.match(line)), i])
                continue
            if not stack:
                continue
            if stripped.count("{") - stripped.count("}") < 0:
                is_entry, start = stack.pop()
                if is_entry:
                    entries.append((start, i))
        return entries


    def rewrite_entry(lines, start, end, prefix, dtb_file):
        """Drop stale devicetree lines and add one after the entry's initrd line."""
        block = lines[start:end + 1]
        initrd_idx = None
        indent = None
        for j, line in enumerate(block):
            stripped = line.strip()
            if stripped.startswith("initrd ") or stripped == "initrd":
                initrd_idx = j
                indent = line[: len(line) - len(line.lstrip())]
                break
        if initrd_idx is None:
            die("menuentry at line " + str(start + 1) + " has no initrd line")

        new_block = []
        for j, line in enumerate(block):
            if DEVICETREE_RE.match(line):
                continue
            new_block.append(line)
            if j == initrd_idx:
                new_block.append(indent + "devicetree " + prefix + "/dtbs/" + dtb_file)
        return new_block


    def main():
        dtb_name = None
        args = sys.argv[1:]
        boot_dir = os.environ.get("BOOT_DIR")
        if boot_dir is None and len(args) > 1:
            boot_dir, args = args[0], args[1:]
        if boot_dir is None:
            boot_dir = "/boot"
        if args:
            dtb_name = args[0]
        if not dtb_name:
            die("missing device tree name argument")

        cfg = os.path.join(boot_dir, "grub", "grub.cfg")
        try:
            with open(cfg, "r", encoding="utf-8", errors="surrogateescape") as handle:
                lines = handle.read().splitlines()
        except OSError as exc:
            die("cannot read " + cfg + ": " + str(exc))

        entries = find_menuentries(lines)
        if not entries:
            die("no GRUB menuentry found in " + cfg)

        dtbs_dir = os.path.join(boot_dir, "dtbs")
        os.makedirs(dtbs_dir, exist_ok=True)
        dtb_base = os.path.basename(dtb_name)

        # Phase 1: resolve every NixOS entry's DTB and stage it under its hash.
        plan = []
        referenced = set()
        for start, end in entries:
            block = lines[start:end + 1]
            kernel_path = None
            generation = None
            for line in block:
                match = LINUX_RE.match(line)
                if not match:
                    continue
                candidate = match.group(1)
                init = INIT_RE.search(match.group(2))
                if "/kernels/" in candidate and init:
                    kernel_path = candidate
                    generation = init.group(1)
                    break
            if generation is None:
                continue

            prefix = kernel_path.split("/kernels/", 1)[0]
            source = os.path.realpath("/nix/store/" + generation + "/dtbs/" + dtb_name)
            if not os.path.isfile(source):
                die("device tree of generation " + generation + " not found: " + source)
            match = STORE_HASH_RE.match(source)
            if not match:
                die("cannot extract store hash from " + source)

            hashed = match.group(1) + "-" + dtb_base
            dest = os.path.join(dtbs_dir, hashed)
            if not os.path.exists(dest):
                tmp = dest + ".tmp"
                try:
                    shutil.copyfile(source, tmp)
                    os.chmod(tmp, 0o644)
                    os.replace(tmp, dest)
                except OSError as exc:
                    if os.path.exists(tmp):
                        os.unlink(tmp)
                    die("cannot stage " + dest + ": " + str(exc))
                note("staged " + hashed + " (generation " + generation + ")")
            else:
                note("reused " + hashed + " (generation " + generation + ")")
            referenced.add(hashed)
            plan.append((start, end, prefix, hashed))

        if not plan:
            die("no NixOS boot entries (linux ... /kernels/... init=/nix/store/.../init) found in " + cfg)

        # Phase 2: rewrite grub.cfg in memory; nothing is written before this point.
        new_lines = []
        cursor = 0
        for start, end, prefix, hashed in plan:
            new_lines.extend(lines[cursor:start])
            new_lines.extend(rewrite_entry(lines, start, end, prefix, hashed))
            cursor = end + 1
        new_lines.extend(lines[cursor:])

        if new_lines != lines:
            text = "\n".join(new_lines) + "\n"
            tmp_cfg = cfg + ".tmp"
            try:
                with open(tmp_cfg, "w", encoding="utf-8", errors="surrogateescape") as handle:
                    handle.write(text)
                os.replace(tmp_cfg, cfg)
            except OSError as exc:
                if os.path.exists(tmp_cfg):
                    os.unlink(tmp_cfg)
                die("cannot rewrite " + cfg + ": " + str(exc))
            note("updated " + cfg)
        else:
            note("unchanged " + cfg)

        # Phase 3: garbage-collect unreferenced hashed DTBs (never qcom/ or unhashed).
        for name in sorted(os.listdir(dtbs_dir)):
            if not HASHED_DTB_RE.match(name) or name in referenced:
                continue
            path = os.path.join(dtbs_dir, name)
            if os.path.islink(path) or not os.path.isfile(path):
                continue
            try:
                os.unlink(path)
            except OSError as exc:
                die("cannot remove stale " + path + ": " + str(exc))
            note("removed stale " + name)


    if __name__ == "__main__":
        main()
  '';

  # WirePlumber fragment for the split camera instance
  # (`wireplumber-camera.service`) only. It is deliberately *not* part of
  # `services.pipewire.wireplumber.extraConfig`: that set is built into
  # `wireplumber-configs`, whose `52-mahua-split-camera` disables
  # `hardware.video-capture` for the `main` profile and must never reach the
  # camera instance. This package is instead handed to the camera unit through
  # its own `XDG_DATA_DIRS` (see `wireplumber-camera.environment` below), so the
  # two instances see disjoint fragment sets.
  #
  # `50-mahua-camera.conf`:
  #   * `monitor.v4l2.rules` hides the 16 CAMSS DMA nodes (`/dev/video0..15`)
  #     and the v4l2loopback virtual camera from PipeWire. They are raw ISP
  #     capture channels with no usable format negotiation (they show up as 16
  #     identical "Qualcomm Camera Subsystem [v4l2]" devices and apps pick the
  #     wrong one), and the loopback is the *output* of
  #     `mahua-camera-v4l2-relay`, so exposing it as a source would invite the
  #     relay to pick up its own output.
  #
  #     Match keys, and why not `api.v4l2.cap.driver`: WirePlumber applies these
  #     rules in `monitors/v4l2/create-device.lua`, on the properties emitted by
  #     PipeWire's `api.v4l2.enum.udev` SPA device *before* the SPA v4l2 device
  #     is created, so only udev-derived keys exist there
  #     (`spa/plugins/v4l2/v4l2-udev.c: emit_object_info()`). `api.v4l2.cap.driver`
  #     comes from `VIDIOC_QUERYCAP` inside `libspa-v4l2`, i.e. it appears only
  #     *after* activation, so a rule matching on it never fires — verified on
  #     this machine by running a second `wireplumber -p <v4l2-only>` against the
  #     live daemon: `device.bus-path`, `device.product.name` and `device.name`
  #     rules each removed all 16 devices (19 device objects with the rule vs 35
  #     without), while an `api.v4l2.cap.driver` rule changed nothing. The keys
  #     used below are the udev ones: `device.bus-path` is `ID_PATH`
  #     (`platform-acb6000.isp`, the CAMSS ISP instance), `device.product.name`
  #     is `ID_V4L_PRODUCT` (= `v4l2_capability.card`), and `device.description`
  #     is what `monitors/v4l2/name-device.lua` derives from it. Real external
  #     USB UVC webcams are untouched: their bus-path is `pci-*`/`usb-*` and
  #     their card name is the model, not either string below.
  #   * `monitor.libcamera.rules` gives the ov08x40 node a stable human name.
  #     WirePlumber's own `name-node.lua` would call it "Built-in Front Camera"
  #     if the sensor reported a location; the DT `orientation`/`rotation`
  #     properties now do, so this rule mainly guarantees the name regardless.
  wireplumberCameraConfig = pkgs.runCommandLocal "wireplumber-camera-config" { } ''
    mkdir -p $out/share/wireplumber/wireplumber.conf.d
    cat > $out/share/wireplumber/wireplumber.conf.d/50-mahua-camera.conf <<'EOF'
    monitor.v4l2.rules = [
      # The 16 CAMSS DMA capture nodes (msm_vfe0_video0..3, ...).
      {
        matches = [
          { "device.bus-path" = "platform-acb6000.isp" }
          { "device.product.name" = "Qualcomm Camera Subsystem" }
        ]
        actions = {
          update-props = {
            "device.disabled" = true
          }
        }
      }
      # The v4l2loopback node that `mahua-camera-v4l2-relay` writes to
      # (`card_label="Built-in Camera"` in boot.extraModprobeConfig).
      {
        matches = [
          { "device.product.name" = "Built-in Camera" }
          { "device.description" = "Built-in Camera" }
        ]
        actions = {
          update-props = {
            "device.disabled" = true
          }
        }
      }
    ]

    monitor.libcamera.rules = [
      {
        matches = [
          { "node.name" = "~libcamera_input.*" }
        ]
        actions = {
          update-props = {
            "node.description" = "Built-in Camera"
            "node.nick" = "Built-in Camera"
          }
        }
      }
    ]
    EOF
  '';

  # Watch the 83QR camera privacy shutter (SW_CAMERA_LENS_COVER) and keep the
  # OV08X40 bound only while the slider is open. Stdlib only, no external deps.
  mahuaCameraShutter = pkgs.writeText "mahua-camera-shutter.py" ''
    #!/usr/bin/env python3
    """Bind/unbind the OV08X40 camera around the 83QR privacy shutter.

    The Yoga Slim 7 14Q8Y11 (83QR) exposes its sliding camera shutter as a
    gpio-keys switch (SW_CAMERA_LENS_COVER). While the shutter is closed the
    sensor must not be probed, so the ov08x40 I2C client is unbound; opening
    the shutter rebinds it. Every device path is discovered at run time:
    neither the gpio-keys node name nor the I2C adapter number is stable.

    Runs once at boot (applying the current slider state) and then blocks on
    the evdev node.

    Ordering is load-bearing in both directions, because libcamera's "simple"
    pipeline holds `/dev/media0` and the `/dev/v4l-subdev*` nodes open while it
    streams, and unbinding the sensor underneath an active pipeline is the race
    this daemon exists to avoid:

      * closing: stop `mahua-camera-v4l2-relay` and then
        `wireplumber-camera` in every session *first* (so the media device and
        subdevs are closed), unbind ov08x40, then start
        `wireplumber-camera` again so an external USB UVC webcam still works
        without the built-in sensor.
      * opening: bind ov08x40, wait (25 ms poll, 2 s cap) for udev to publish
        `/sys/bus/i2c/devices/<dev>/video4linux/v4l-subdev*` instead of
        sleeping blindly, then restart `wireplumber-camera` (and the relay, if
        PipeWire is running) so the new subdev is enumerated.

    Only the split camera instance is restarted: the main `wireplumber.service`
    keeps Bluetooth, ALSA and policy running, so a shutter flip never drops
    audio or re-probes the ADSP.

    Shutter edges are coalesced for SETTLE_SECONDS, and after every transition
    the queued evdev events are drained and the live switch state is re-read
    with EVIOCGSW: if the physical slider moved during the transition the
    daemon converges immediately on the real hardware state, so the software
    state can never drift from or lag behind the slider. `StartLimitIntervalSec
    = 0` on both camera units means the restarts need no cooldown. Stdlib only.
    """

    import errno
    import fcntl
    import glob
    import os
    import pwd
    import select
    import struct
    import subprocess
    import sys
    import time

    EV_SW = 0x05
    SW_CAMERA_LENS_COVER = 0x09
    DRIVER = "ov08x40"
    SWITCH_NAME = "camera-privacy-switch"
    SYSTEMCTL = "${pkgs.systemd}/bin/systemctl"

    # The split camera-only WirePlumber instance (`wireplumber -p
    # video-capture`), never the main `wireplumber.service`, plus the V4L2
    # compatibility relay that consumes its libcamera node.
    CAMERA_SESSION_UNIT = "wireplumber-camera.service"
    RELAY_SESSION_UNIT = "mahua-camera-v4l2-relay.service"

    # struct input_event on 64-bit Linux: tv_sec, tv_usec, type, code, value.
    INPUT_EVENT = struct.Struct("<qqHHi")

    # A shutter burst (e.g. open/close chatter) must stay quiet for
    # SETTLE_SECONDS before the transition runs. Short on purpose: systemd's
    # default StartLimitBurst=5 / StartLimitIntervalSec=10s is neutralised by
    # `StartLimitIntervalSec = 0` on both camera units, so there is no cooldown
    # to respect and the slider feels immediate.
    SETTLE_SECONDS = 0.15

    # Opening: `ov08x40` binding is synchronous, but the v4l-subdev appears only
    # when udev processes the uevent. Poll instead of sleeping blind.
    SUBDEV_POLL_INTERVAL = 0.025
    SUBDEV_TIMEOUT = 2.0

    # A convergence loop is bounded: the switch is already settled when it
    # starts, so more than a couple of iterations means the hardware is
    # genuinely flapping and the next evdev edge will pick it up.
    MAX_CONVERGE_STEPS = 4

    # _IOC(_IOC_READ, 'E', 0x1b, sizeof(unsigned long)) -> 0x8008451b on 64-bit.
    _IOC_READ = 2
    EVIOCGSW = (
        (_IOC_READ << 30)
        | (struct.calcsize("l") << 16)
        | (ord("E") << 8)
        | 0x1B
    )


    def log(message):
        print("mahua-camera-shutter: " + message, flush=True)


    def cap_bit(text, bit):
        """Test a bit in a /sys .../capabilities/* hex bitmap."""
        chunks = text.strip().split(",")
        index = bit // 32
        if index >= len(chunks):
            return False
        try:
            value = int(chunks[index], 16)
        except ValueError:
            return False
        return bool(value & (1 << (bit % 32)))


    def find_i2c_device():
        """Return the ov08x40 I2C client name (e.g. "14-0010"), or None."""
        for path in sorted(glob.glob("/sys/bus/i2c/devices/*/name")):
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as handle:
                    name = handle.read().strip()
            except OSError:
                continue
            if name == DRIVER:
                return os.path.basename(os.path.dirname(path))
        # Fallback: match the DT compatible instead of the driver-chosen name.
        for path in sorted(glob.glob("/sys/bus/i2c/devices/*/of_node/compatible")):
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as handle:
                    compatible = handle.read()
            except OSError:
                continue
            if "ovti,ov08x40" in compatible:
                return os.path.basename(os.path.dirname(os.path.dirname(path)))
        return None


    def find_switch_device():
        """Return the /dev/input/eventN node for SW_CAMERA_LENS_COVER, or None."""
        for sysfs in sorted(glob.glob("/sys/class/input/event*/device")):
            node = "/dev/input/" + os.path.basename(os.path.dirname(sysfs))
            if not os.path.exists(node):
                continue
            try:
                with open(os.path.join(sysfs, "name"), "r", encoding="utf-8",
                          errors="replace") as handle:
                    name = handle.read().strip()
            except OSError:
                name = ""
            if name == SWITCH_NAME:
                return node
            try:
                with open(os.path.join(sysfs, "capabilities", "sw"), "r",
                          encoding="utf-8") as handle:
                    caps = handle.read()
            except OSError:
                continue
            if cap_bit(caps, SW_CAMERA_LENS_COVER):
                return node
        return None


    def read_switches(fd):
        buf = bytearray(struct.calcsize("l"))
        fcntl.ioctl(fd, EVIOCGSW, buf, True)
        return int.from_bytes(buf, sys.byteorder)


    def is_bound(dev):
        return os.path.exists("/sys/bus/i2c/devices/%s/driver" % dev)


    def set_bound(dev, bound):
        """Bind or unbind dev; return the action performed, or None on failure."""
        action = "bind" if bound else "unbind"
        path = "/sys/bus/i2c/drivers/%s/%s" % (DRIVER, action)
        if not os.path.exists(path):
            log("no %s; cannot %s %s" % (path, action, dev))
            return None
        try:
            with open(path, "w", encoding="utf-8") as handle:
                handle.write(dev)
        except OSError as exc:
            log("failed to write %s to %s: %s" % (dev, path, exc))
            return None
        log(
            "camera privacy shutter %s -> %s %s"
            % ("opened" if bound else "closed", "unbound" if not bound else "bound", dev)
        )
        return action


    def user_command(user, *args):
        """Run `systemctl --user <args>` inside user's session; return result."""
        return subprocess.run(
            [SYSTEMCTL, "--machine=%s@.host" % user, "--user"] + list(args),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            timeout=5,
        )


    def user_unit_state(user, unit):
        """Return the `is-active` state of unit in user's session, or None."""
        try:
            result = user_command(user, "is-active", unit)
        except (OSError, subprocess.SubprocessError) as exc:
            log("cannot query %s for %s: %s" % (unit, user, exc))
            return None
        return result.stdout.decode("utf-8", "replace").strip()


    def run_user_command(user, *args):
        """Run `systemctl --user <args>` for user; return True on success."""
        try:
            result = user_command(user, *args)
        except (OSError, subprocess.SubprocessError) as exc:
            log("%s for %s failed: %s" % (" ".join(args), user, exc))
            return False
        if result.returncode != 0:
            log(
                "%s for %s exited %d: %s"
                % (
                    " ".join(args),
                    user,
                    result.returncode,
                    result.stdout.decode("utf-8", "replace").strip(),
                )
            )
            return False
        return True


    def session_users():
        """Yield the user name of every session with a live user bus."""
        for bus in sorted(glob.glob("/run/user/*/bus")):
            uid = os.path.basename(os.path.dirname(bus))
            if not uid.isdigit():
                continue
            try:
                yield pwd.getpwuid(int(uid)).pw_name
            except KeyError:
                log("no passwd entry for uid %s; skipping session" % uid)


    def pipewire_active(user):
        return user_unit_state(user, "pipewire.service") == "active"


    def stop_camera_units():
        """Stop the relay and the camera WirePlumber in every session.

        This runs *before* ov08x40 is unbound: libcamera's "simple" pipeline
        keeps /dev/media0 and the /dev/v4l-subdev* nodes open while it streams,
        and unbinding the sensor underneath it is the race that wedges the
        pipeline. The relay is stopped first because it is the one holding a
        pipewiresrc connection to the libcamera node.
        """
        for user in session_users():
            for unit in (RELAY_SESSION_UNIT, CAMERA_SESSION_UNIT):
                if user_unit_state(user, unit) in ("active", "activating", "reloading"):
                    log("stopping %s for %s" % (unit, user))
                    run_user_command(user, "stop", unit)


    def start_camera_monitor():
        """Start `wireplumber-camera` in every session that runs PipeWire.

        Used after the sensor has been unbound: the camera instance still
        enumerates external USB UVC webcams, it just has no ov08x40 any more.

        This also pulls `mahua-camera-v4l2-relay` back in through its
        `WantedBy=wireplumber-camera.service`, which is intentional: while the
        shutter is closed the relay keeps `/dev/video20` alive with its black
        splash frame instead of leaving a device that V4L2 apps cannot open, and
        its input pipeline stays NULL because there is no libcamera node to
        subscribe to.
        """
        for user in session_users():
            if not pipewire_active(user):
                log("no PipeWire session for %s; not starting camera monitor" % user)
                continue
            log("starting %s for %s" % (CAMERA_SESSION_UNIT, user))
            run_user_command(user, "reset-failed", CAMERA_SESSION_UNIT)
            run_user_command(user, "start", CAMERA_SESSION_UNIT)


    def refresh_camera_monitor():
        """Restart the camera WirePlumber (and relay) in every user session.

        libcamera's "simple" pipeline only enumerates /dev/media0 subdevs when
        WirePlumber starts, so an ov08x40 bind is invisible to it.

        Only `wireplumber-camera.service` (`wireplumber -p video-capture`) is
        restarted. The main `wireplumber.service` (Bluetooth, ALSA, policy,
        metadata) is never touched, so flipping the shutter cannot drop
        Bluetooth audio or re-probe ALSA/ADSP.

        `reset-failed` followed by `try-restart` is a trap: reset-failed moves
        a failed unit to inactive (dead), where try-restart is a no-op, so a
        start-limit failure would never recover. Failed units are therefore
        reset and then restarted explicitly. Sessions with neither the camera
        instance (active or failed) nor PipeWire active are skipped so no
        camera WirePlumber is spawned where nothing consumes it.

        The relay is restarted afterwards (it needs the libcamera node to have
        been re-enumerated first) and only where PipeWire is up.
        """
        for user in session_users():
            camera = user_unit_state(user, CAMERA_SESSION_UNIT)
            if camera is None:
                continue
            if camera == "failed":
                steps = ("reset-failed", "restart")
            elif camera == "active":
                steps = ("restart",)
            elif pipewire_active(user):
                # PipeWire is up but the camera instance is not: bring it back.
                steps = ("start",)
            else:
                log("no PipeWire session for %s; not starting camera monitor" % user)
                continue
            log("refreshing %s for %s (%s)" % (CAMERA_SESSION_UNIT, user, " + ".join(steps)))
            for step in steps:
                if not run_user_command(user, step, CAMERA_SESSION_UNIT):
                    break

            if not pipewire_active(user):
                continue
            relay = user_unit_state(user, RELAY_SESSION_UNIT)
            if relay == "failed":
                run_user_command(user, "reset-failed", RELAY_SESSION_UNIT)
            log("restarting %s for %s" % (RELAY_SESSION_UNIT, user))
            run_user_command(user, "restart", RELAY_SESSION_UNIT)


    def wait_for_subdev(dev):
        """Wait until udev published the sensor's v4l-subdev; return True if seen."""
        pattern = "/sys/bus/i2c/devices/%s/video4linux/v4l-subdev*" % dev
        deadline = time.monotonic() + SUBDEV_TIMEOUT
        while True:
            if glob.glob(pattern):
                return True
            if time.monotonic() >= deadline:
                log("no v4l-subdev for %s after %.1fs; continuing" % (dev, SUBDEV_TIMEOUT))
                return False
            time.sleep(SUBDEV_POLL_INTERVAL)


    def transition(dev, closed):
        """Drive the hardware to the requested shutter state; return the action."""
        if closed:
            if not is_bound(dev):
                # Already unbound: no pipeline work needed.
                return None
            # Order matters: close the pipelines first, then unbind, then bring
            # the camera monitor back for external USB UVC webcams.
            stop_camera_units()
            action = set_bound(dev, False)
            start_camera_monitor()
            return action
        if is_bound(dev):
            return None
        action = set_bound(dev, True)
        wait_for_subdev(dev)
        refresh_camera_monitor()
        return action


    def drain_events(fd, buffered, timeout):
        """Read whatever input events are ready into buffered.

        Wait at most timeout seconds (None blocks); return False on timeout.
        Raise EOFError when the node reports EOF; OSError propagates.
        """
        readable, _, _ = select.select([fd], [], [], timeout)
        if not readable:
            return False
        data = os.read(fd, INPUT_EVENT.size * 32)
        if not data:
            raise EOFError
        buffered += data
        return True


    def take_shutter_values(buffered):
        """Consume complete input_event records; return SW_CAMERA_LENS_COVER values."""
        values = []
        while len(buffered) >= INPUT_EVENT.size:
            _sec, _usec, etype, code, value = INPUT_EVENT.unpack_from(buffered, 0)
            del buffered[:INPUT_EVENT.size]
            if etype == EV_SW and code == SW_CAMERA_LENS_COVER:
                values.append(1 if value else 0)
        return values


    def read_shutter_closed(fd):
        """Return 1 if the physical shutter is closed right now, else 0."""
        return 1 if read_switches(fd) & (1 << SW_CAMERA_LENS_COVER) else 0


    def converge(dev, fd, buffered, closed):
        """Apply the state, then follow the *physical* switch if it moved.

        The transition takes real time (unit stops, udev, restarts), and the
        slider can be flipped again while it runs. Instead of trusting the
        event that triggered it, the queued events are drained and the live
        state is re-read with EVIOCGSW afterwards, so the software state
        converges on the hardware and can neither drift nor lag behind it.
        """
        for _step in range(MAX_CONVERGE_STEPS):
            transition(dev, closed)
            while drain_events(fd, buffered, 0):
                pass
            take_shutter_values(buffered)
            live = read_shutter_closed(fd)
            if live == closed:
                return
            log(
                "shutter moved during transition (now %s); converging"
                % ("closed" if live else "open")
            )
            closed = live
        log("shutter still moving after %d steps; waiting for the next edge" % MAX_CONVERGE_STEPS)


    def main():
        node = find_switch_device()
        if node is None:
            # Older DTBs have no gpio-keys switch yet: exit 0 so systemd does not
            # restart-loop; the state is reapplied on the next boot.
            log("no SW_CAMERA_LENS_COVER input device (%s); nothing to do" % SWITCH_NAME)
            return 0

        dev = find_i2c_device()
        if dev is None:
            # The switch is there, so the new DTB is in use and the sensor is
            # only deferred (e.g. ov08x40 still waiting on qcom_pm8008). Exit 1
            # so systemd retries via RestartSec instead of idling until reboot.
            log("no %s I2C device under /sys/bus/i2c/devices yet; retrying" % DRIVER)
            return 1

        try:
            fd = os.open(node, os.O_RDONLY)
        except OSError as exc:
            log("cannot open %s: %s" % (node, exc))
            return 0 if exc.errno in (errno.ENODEV, errno.ENOENT) else 1

        try:
            try:
                closed = read_shutter_closed(fd)
            except OSError as exc:
                log("EVIOCGSW on %s failed: %s" % (node, exc))
                return 0
            buffered = bytearray()
            converge(dev, fd, buffered, closed)
            log("watching %s for SW_CAMERA_LENS_COVER on %s" % (node, dev))

            while True:
                try:
                    while not drain_events(fd, buffered, None):
                        pass
                    latest = take_shutter_values(buffered)
                    if not latest:
                        continue
                    # Coalesce a burst: act only once the slider has been quiet
                    # for SETTLE_SECONDS, using the last value seen, so a quick
                    # open/close flick yields a single transition.
                    try:
                        while drain_events(fd, buffered, SETTLE_SECONDS):
                            moved = take_shutter_values(buffered)
                            if moved:
                                latest = moved
                    except EOFError:
                        # Node gone mid-burst: apply the last state seen before
                        # leaving, as the per-edge version did.
                        transition(dev, latest[-1])
                        log("%s reached EOF; exiting" % node)
                        return 0
                    # converge() re-reads EVIOCGSW, so the event value is only
                    # the trigger: a flip during the transition wins.
                    converge(dev, fd, buffered, latest[-1])
                except EOFError:
                    log("%s reached EOF; exiting" % node)
                    return 0
                except OSError as exc:
                    if exc.errno == errno.EINTR:
                        continue
                    if exc.errno in (errno.ENODEV, errno.ENOENT):
                        log("%s disappeared; exiting" % node)
                        return 0
                    raise
        finally:
            os.close(fd)


    if __name__ == "__main__":
        sys.exit(main())
  '';
in
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/fonts.nix
    ../../modules/core.nix
    ../../modules/fido.nix
    ../../modules/udiskie.nix
    ../../modules/reaper.nix
    ../../modules/audio.nix
    ../../modules/obs.nix
    ../../modules/keyring.nix
    ../../modules/flatpak.nix
    ../../modules/nix-ld.nix
    ../../modules/networking.nix
    ../../modules/tailscale.nix
    ../../modules/tailnet-access.nix
    ../../modules/sing-box.nix
    ../../modules/virtualisation.nix
    ../../modules/hyprland.nix
    ../../modules/joyshockmapper.nix
    ../../modules/ntsync.nix
    inputs.sops-nix.nixosModules.sops
    ../../secrets/sops-nix.nix
  ];

  services.joyshockmapper.enable = true;

  services.udev.packages = [
    pkgs.yubikey-personalization
  ];

  services.udev.extraRules = ''
    # 2.4GHz/Dongle
    KERNEL=="hidraw*", ATTRS{idVendor}=="2dc8", ATTRS{idProduct}=="6012", MODE="0660", GROUP="input"
    # Bluetooth
    KERNEL=="hidraw*", KERNELS=="*2DC8:6012*", MODE="0660", GROUP="input"

    # ── Suspend (s2idle) wakeup sources (Lenovo 83QR / Kalambo) ────────────
    # Keep: PMIC pwrkey, gpio-keys (lid open), keyboard 0-003a,
    #       qcom-battmgr-ac and qcom-battmgr-usb (charger insertion).

    # PCIe root ports (0004:00:00.0 WCN7850 Wi-Fi, 0005:00:00.0 NVMe):
    # qcom-pcie asserts PERST and powers down the PHY in .suspend_noirq, so
    # WAKE#/CLKREQ# assertions only cause immediate spurious resumes.
    ACTION=="add|bind", SUBSYSTEM=="pci", DRIVER=="pcieport", ATTR{power/wakeup}="disabled"

    # USB dwc3-qcom controllers carry wakeup-source in glymur.dtsi and can
    # trigger spurious resumes during USB-C link renegotiation.
    ACTION=="add|bind", SUBSYSTEM=="platform", DRIVER=="dwc3-qcom", ATTR{power/wakeup}="disabled"

    # ADSP / CDSP / SOCCP remoteprocs: APSS stays up in s2idle so SMP2P/GLINK
    # IRQs are delivered without remoteproc wakeup armed.
    ACTION=="add|bind", SUBSYSTEM=="platform", DRIVER=="qcom_q6v5_pas", ATTR{power/wakeup}="disabled"

    # Touchpad (ELAN06FA on i2c0): prevent palm/bag spurious wakes; lid-open,
    # power button, and keyboard remain enabled wakeup sources.
    ACTION=="add|bind", SUBSYSTEM=="i2c", ATTR{modalias}=="of:Ntouchpad*", ATTR{power/wakeup}="disabled"

    # Re-apply AC vs battery CPU/GPU frequency caps whenever a charger is
    # plugged or unplugged (`qcom-battmgr-{ac,usb,wls}` emit `change` events).
    ACTION=="change", SUBSYSTEM=="power_supply", KERNEL=="qcom-battmgr-*", RUN+="${pkgs.systemd}/bin/systemctl start --no-block mahua-power-profile.service"

    # ── Runtime PM on the unused USB controllers (battery life) ────────────
    # dwc3 core takes a pm_runtime_forbid() reference in .probe, so the glue
    # devices never autosuspend by default. Writing power/control="auto" drops
    # that reference (drivers/base/power/runtime.c: pm_runtime_allow()); the
    # glue then idles after its 5 s autosuspend delay and dwc3_qcom_suspend()
    # gates the controller clocks + interconnect paths. Only the two
    # controllers that carry NO pmic-glink Type-C connector are matched:
    #   a200000.usb  usb_hs  usb1         (eUSB2 phy fa0000)
    #   a400000.usb  usb_mp  usb2 + usb3  (eUSB2 fa1000/fa2000, QMP fa3000/fa5000)
    # The three Type-C controllers are deliberately NOT matched and stay at
    # pm_runtime_forbid()'s default power/control="on":
    #   a600000.usb  usb_0  usb6 + usb7  SID=0x1420  (eUSB2 fd3000, QMP fd5000; YubiKey at 6-1)
    #   a800000.usb  usb_1  usb8 + usb9  SID=0x1460  (eUSB2 fdd000, QMP fde000)
    #   a000000.usb  usb_2  usb4 + usb5  SID=0x420   (eUSB2 88e0000, QMP 88e1000)
    #
    # Why the Type-C controllers cannot autosuspend either -- this supersedes
    # the earlier "only a600000.usb is excluded" rule: keeping just the QMP
    # combo PHYs at power/control="on" (commit 54eb436) was NOT sufficient,
    # because pmic_glink_altmode_worker re-configures those PHYs while the
    # dwc3-qcom controller underneath is runtime-suspended, and the two states
    # fight:
    #   pmic_glink_altmode_worker -> qmp_combo_reconfigure_phy
    #   gcc_usb3_*_phy_com_aux_clk status stuck at 'off'   (-EBUSY -> -16)
    #   usb-*-port1: HS-PHY not in L2
    #   arm-smmu: Unhandled context fault: Format=2 TF, SID=0x420
    #   xhci-hcd.N.auto: Host System Error (USBSTS 0x101d)
    # and that xHCI/SMMU fault storm ends in an RPMH (rsc) transaction timeout
    # plus a GPU hangcheck reset, which surfaces in userspace as Hyprland
    # aborting on `glGetGraphicsResetStatus() != GL_NO_ERROR`.
    # Only usb_hs (a200000) and usb_mp (a400000) have no pmic-glink connector,
    # so no altmode worker ever touches them and they suspend cleanly.
    ACTION=="add|bind", SUBSYSTEM=="platform", DRIVER=="dwc3-qcom", KERNEL=="a200000.usb|a400000.usb", ATTR{power/control}="auto"

    # Their xHCI children (xhci-hcd.{1,2}.auto). xhci_plat_probe() also
    # calls pm_runtime_forbid() -- "users should enable runtime pm using
    # power/control in sysfs" -- and the root hubs (usb1/2/3) are
    # already autosuspended, so dropping the forbid reference lets the
    # controller idle. `bind` matters because mahua-sleep-quirks rebinds these
    # devices on every resume, which re-runs xhci_plat_probe() and restores
    # power/control="on".
    #
    # The two parents are whitelisted by name on purpose: a negated KERNELS
    # match CANNOT exclude a parent. KERNELS/ATTRS walk the device and every
    # ancestor, and `!=` is true as soon as *any* of them fails to match -- so
    # `KERNELS!="a600000.usb"` was true for xhci-hcd.4.auto itself (its own
    # KERNEL is "xhci-hcd.4.auto"), and udev happily wrote "auto" there:
    #   udevadm test --action=add .../a600000.usb/xhci-hcd.4.auto
    #     -> 99-local.rules: ATTR{power/control}="auto"   (wrong, control=suspended)
    # A positive KERNELS match is only true when the device or one of its
    # parents really carries that name, i.e. exactly the two non-Type-C
    # controllers (usb_hs, usb_mp), and never a600000/a800000/a000000.usb.
    ACTION=="add|bind", SUBSYSTEM=="platform", DRIVER=="xhci-hcd", KERNEL=="xhci-hcd.*.auto", KERNELS=="a200000.usb|a400000.usb", ATTR{power/control}="auto"

    # NOT covered on purpose: the QMP combo PHYs (88e1000 on a000000,
    # fa3000 + fa5000 on a400000, fde000 on a800000, fd5000 on a600000) must
    # stay at pm_runtime_forbid()'s default power/control="on" too -- pinning
    # the controllers does not make them safe to autosuspend, because the
    # altmode worker drives them independently of the controller's RPM state.
    # qmp_combo_runtime_suspend() disables the
    # PHY clocks without checking qmp->init_count, so a PHY that runtime-
    # suspends underneath an initialised instance comes back half-off:
    # pmic_glink_altmode_worker -> qmp_combo_typec_{switch,mux}_set() re-inits
    # it *without* taking a runtime-PM reference, and qmp_combo_com_init() then
    # fails with
    #   gcc_usb3_*_phy_com_aux_clk status stuck at 'off'  (-EBUSY -> phy init failed --> -110)
    # which kills the xHCI probe
    #   xhci-hcd.N.auto: Host halt failed, -110 / can't setup: -110
    #   xhci-hcd.N.auto: probe with driver xhci-hcd failed with error -110
    # and leaves xhci_plat_probe()'s `hcd` NULL. The next controller idle then
    # dereferences it in
    #   dwc3_qcom_suspend() -> dwc3_qcom_read_usb2_speed()   hcd->self.root_hub (+0x58)
    #   Unable to handle kernel NULL pointer dereference at virtual address ...0058
    # from pm_runtime_work, wedging the glue device in RPM_SUSPENDING forever
    # (power/runtime_status reads "suspending") and taking the port with it.
    # The pin costs no power on the one allowlisted controller that still
    # autosuspends (usb_mp/a400000): dwc3_qcom_suspend() gates its clocks +
    # interconnect paths and dwc3_suspend_common() calls phy_exit() on the
    # idle PHY, so the PHY is powered down whenever the controller is.
    # The M31 eUSB2 PHYs (88e0000/fa0000/fa1000/fa2000/fdd000) are absent for a
    # different reason: qcom-m31eusb2-phy implements no runtime PM at all
    # (power/runtime_enabled reads "disabled", runtime_status "unsupported"),
    # so "auto" there would be a no-op that only makes power/control lie.

    # ── Runtime PM pin: SoundWire master + WSA884x speaker amps ───────────
    # Symptom without it: after PipeWire's 5 s ALSA idle suspend the speaker
    # sink is dead for the rest of the boot and every playback fails with
    #   qcom-soundwire 6c80000.soundwire: swrm_wait_for_wr_fifo_avail err write overflow
    #   wsa884x-codec sdw:1:0:0217:0204:00:0: ASoC error (-61): at
    #     snd_soc_pcm_component_pm_runtime_get() on sdw:1:0:0217:0204:00:0
    #   MultiMedia1 Playback: ASoC error (-61) ... (-ENODATA)
    # The amp is UNATTACHED: its runtime_resume() writes into the SoundWire
    # write FIFO while the master is still resuming, the FIFO reports the
    # overflow, enumeration never completes, and every later PCM open fails.
    #
    # So both ends of the bus stay runtime-PM-active. This does NOT undo the
    # idle power win: what saves ~0.7-1.1 W is the *PCM/q6apm graph* being
    # torn down 5 s after silence (`51-mahua-audio` keeps PipeWire's default
    # suspend timeout), which is independent of these two devices.
    #
    # `power/autosuspend_delay_ms = -1` is the load-bearing write: with
    # `use_autosuspend` set, `update_autosuspend()` (drivers/base/power/
    # runtime.c) bumps the usage count so the device can never runtime-suspend
    # *and* calls `rpm_resume()`, which also rescues one that suspended before
    # udev got here. `power/control = "on"` (`pm_runtime_forbid()`) is the
    # belt-and-braces equivalent. `bind` is matched too so a driver rebind
    # re-applies the pin.
    ACTION=="add|bind", SUBSYSTEM=="platform", DRIVER=="qcom-soundwire", KERNEL=="6c80000.soundwire", ATTR{power/autosuspend_delay_ms}="-1", ATTR{power/control}="on"
    # Matched on DRIVER, not KERNEL: the slave names (`sdw:<bus>:0:0217:0204:00:<n>`)
    # depend on enumeration order, `wsa884x-codec` is the driver binding both amps.
    ACTION=="add|bind", SUBSYSTEM=="soundwire", DRIVER=="wsa884x-codec", ATTR{power/autosuspend_delay_ms}="-1", ATTR{power/control}="on"

    # NOT covered on purpose:
    # - NVMe 0005:01:00.0: nvme_dev_pm_ops has no .runtime_suspend/.runtime_resume
    #   (drivers/nvme/host/pci.c), and pci_pm_runtime_suspend() falls through to
    #   pci_finish_runtime_suspend() when the driver has no callback, i.e. the
    #   controller would be put into D3hot behind the nvme driver's back. The
    #   SSD's own power management is APST, already active
    #   (nvme_core.default_ps_max_latency_us=100000).
    # - ath12k 0004:01:00.0 / root port 0004:00:00.0: WCN7850 firmware hangs in
    #   MHI M2, which is why mahua-sleep-quirks unbinds it around s2idle.
  '';

  # Disabled during bring-up: an unattended rebuild would pull nixpkgs' stock
  # kernel, stripping linuxPackages_mahua, and could trigger a multi-hour kernel
  # rebuild on this machine. Upgrade manually.
  system.autoUpgrade.enable = false;
  system.autoUpgrade.allowReboot = false;

  # OBS's own virtual camera is forced off: `programs.obs-studio
  # .enableVirtualCamera` adds *another* `v4l2loopback` to
  # `boot.extraModulePackages` and, worse, writes its own
  # `options v4l2loopback ...` line to `boot.extraModprobeConfig`, which would
  # either conflict with the `exclusive_caps=1 video_nr=20 card_label="Built-in
  # Camera"` line below or silently win over it (both are appended to the same
  # modprobe.d file). The module itself is built here from the same
  # `linuxPackages_mahua` and verified to compile against 7.4-rc3 (0.15.4), and
  # OBS still gets a working virtual camera through `/dev/video20`.
  programs.obs-studio.enableVirtualCamera = lib.mkForce false;

  # Universal V4L2 compatibility for the libcamera-only ov08x40: a
  # `v4l2loopback` device at /dev/video20 that `mahua-camera-v4l2-relay`
  # (systemd.user.services below) feeds from PipeWire on demand.
  #
  # The module is built out-of-tree against `linuxPackages_mahua`; this was
  # verified with
  #   nix build .#nixosConfigurations.yogabook.pkgs.linuxPackages_mahua.v4l2loopback
  # (v4l2loopback 0.15.4, no API drift on 7.4.0-rc3).
  #
  # `exclusive_caps=1` makes the node advertise only OUTPUT caps until the relay
  # opens it and only CAPTURE caps afterwards, which is what V4L2 consumers such
  # as Chrome/Electron require (without it they enumerate a bidirectional device
  # and refuse it). `video_nr=20` keeps it clear of the CAMSS nodes
  # (/dev/video0..15) and of any USB webcam that udev numbers next; with
  # `devices` left at its default of -1 the module derives the device count from
  # `video_nr`, i.e. exactly one device.
  boot.extraModulePackages = [ config.boot.kernelPackages.v4l2loopback ];

  # Hardware Device Tree for Lenovo Yoga Slim 7 14Q8Y11 (Mahua).
  # hardware.deviceTree only selects (and overlays) the DTB package; NixOS's
  # install-grub.pl ignores hardware.deviceTree.name entirely, so the
  # `devicetree` lines in /boot/grub/grub.cfg are written by the per-generation
  # hashed DTB step in boot.loader.grub.extraInstallCommands below.
  #
  # Overlays: `dt/camera-soc-overlay.dts` adds the SoC-level camera stack
  # (CAMSS, CSIPHY0/1/4, CCI0/1 and their TLMM pins) that upstream glymur.dtsi /
  # mahua.dtsi do not describe. The earlier "Option A'" overlay
  # (`regulator-always-on` on `VREG_EDP_3P3`) stays dropped: `VREG_EDP_3P3`
  # already carries `regulator-boot-on` + `regulator_ignore_unused`, so it was a
  # Stage-1 no-op (the LUKS prompt stayed black with it live in the booted DT)
  # while `regulator-always-on` additionally blocks the panel 3.3 V rail from
  # powering down in `s2idle`. See hosts/yogabook/BRINGUP.md.
  hardware.deviceTree = {
    enable = true;
    name = "qcom/mahua-lenovo-yoga-slim7-14q8y11.dtb";
    overlays = [
      {
        name = "mahua-camera-soc";
        # libfdt applies this overlay to every DTB whose path contains the
        # filter string, and only when the overlay's own `compatible`
        # intersects the base DTB's (see the head of the .dts).
        filter = "mahua-lenovo-yoga-slim7-14q8y11.dtb";
        dtsFile = ./dt/camera-soc-overlay.dts;
      }
      {
        # Persistent ramoops backend (`dt/ramoops-overlay.dts`): a 2 MiB
        # no-map reservation at 0x94000000 inside the verified free
        # `93f00000-a8efffff : System RAM` window, so oops dumps, the rolling
        # kernel console and `/dev/pmsg0` survive a warm reset into
        # `/sys/fs/pstore/`. Backed by PSTORE_RAM/PSTORE_CONSOLE/PSTORE_PMSG
        # in pkgs/linux-mahua/default.nix.
        name = "mahua-ramoops";
        filter = "mahua-lenovo-yoga-slim7-14q8y11.dtb";
        dtsFile = ./dt/ramoops-overlay.dts;
      }
    ];
  };

  # Qualcomm redistributable firmware + wireless-regdb (regulatory.db) +
  # Lenovo 83QR blobs vendored in hosts/yogabook/firmware/.
  hardware.enableRedistributableFirmware = true;
  hardware.firmware = [
    pkgs.wireless-regdb
    # Local derivation instead of a package: the blobs are git-tracked in this
    # repo (hosts/yogabook/firmware/) and there is nothing to fetch or patch.
    #
    # `compressFirmware = false` is load-bearing, and this package must stay
    # uncompressed in /lib/firmware:
    #   * the kernel's fw_get_filesystem_firmware() tries the plain name first
    #     and only then `"$name.zst"`/`"$name.xz"`, so the uncompressed copies
    #     here win over linux-firmware's `.zst` siblings
    #     (ath12k/WCN7850/hw2.0/*, qca/hmtbtfw20.tlv, qca/hmtnv20.*,
    #     qcom/gen80100_*) without needing hiPrio/buildEnv collisions;
    #   * userspace pd-mapper / tqftpserv open `.jsn`/`.mbn` directly from
    #     /lib/firmware and cannot decompress;
    #   * initrd's makeModulesClosure copies firmware by the plain name from
    #     `modinfo -F firmware`, so a compressed package would look "missing".
    # meta.priority = 1 keeps it ahead of linux-firmware (5) in the buildEnv
    # should a future blob ever share an exact path.
    (pkgs.runCommandLocal "mahua-firmware"
      {
        meta.priority = 1;
        compressFirmware = false;
      }
      ''
        mkdir -p $out/lib/firmware
        cp -r ${./firmware}/. $out/lib/firmware/
      ''
    )
  ];
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };
  hardware.graphics.enable = true;

  # Mesa 26.3.0 ships no Adreno X2-45 (chip id 0xc144060020) entry, so both
  # freedreno and turnip refuse to probe the GPU and Hyprland's eglInitialize()
  # dies with EGL_NOT_INITIALIZED. Scoped here via hardware.graphics.package on
  # purpose: overriding pkgs.mesa in overlays/ would invalidate
  # cache.nixos.org for every GUI package in the closure.
  hardware.graphics.package = pkgs.callPackage ../../pkgs/mesa-mahua { };

  # NixOS's built-in `udevd` activation snippet overwrites
  # /sys/module/firmware_class/parameters/path with the Nix store firmware dir.
  # The 83QR blobs now ship declaratively in /lib/firmware (hardware.firmware
  # above), so /var/lib/mahua-firmware is only an optional override: keep it on
  # the search path (harmless when empty, the loader falls back to /lib/firmware)
  # so a new Lenovo blob can be dropped in and probed without a rebuild.
  # /lib/firmware is symlinked here because userspace readers (pd-mapper,
  # tqftpserv) open firmware files by absolute path.
  system.activationScripts.mahuaFirmware = lib.stringAfter [ "udevd" ] ''
    mkdir -p /lib /var/lib/mahua-firmware
    if [ -e "$systemConfig/firmware" ]; then
      ln -sfn "$(readlink -f "$systemConfig/firmware")" /lib/firmware
    fi
    if [ -e /sys/module/firmware_class/parameters/path ]; then
      echo -n "/var/lib/mahua-firmware" > /sys/module/firmware_class/parameters/path
    fi
  '';

  boot = {
    initrd = {
      # FIDO2 unlock opts for cryptroot come from modules/fido.nix.

      # ── Keep the ATNA40CT03-0 eDP panel powered through stage 1 ──────────
      # Stage 1 loads the real display stack (`msm`) because the UEFI GOP
      # scanout is dead by then and `simpledrm` cannot light the panel (see
      # `hardware-configuration.nix`). `panel-samsung-atna33xc20` then
      # runtime-autosuspends 2 s after probe unless the CRTC modeset wins that
      # race, and `atana33xc20_suspend()` powers off `VREG_EDP_3P3` + puts the
      # TCON into DPCD D3, i.e. a black LUKS prompt.
      #
      # The device is `aux-af6c000.displayport-controller` on the `dp-aux` bus,
      # verified with `udevadm info -a -p /sys/bus/dp-aux/devices/...`:
      #   KERNEL=="aux-af6c000.displayport-controller"
      #   SUBSYSTEM=="dp-aux"  DRIVER=="samsung_atana33xc20"
      # `DRIVER` is the sysfs driver name (`atana33xc20_driver.driver.name`),
      # NOT the module name `panel_samsung_atna33xc20`.
      #
      # The rule is race-free by construction: `device_add()` calls
      # `bus_probe_device()` *before* emitting the `add` uevent, so the driver is
      # always bound when udev evaluates `DRIVER`. `bind` is matched too so a
      # rebind re-applies the values.
      #
      # `power/autosuspend_delay_ms = -1` is the load-bearing write: with
      # `use_autosuspend` set, `update_autosuspend()` (drivers/base/power/
      # runtime.c) bumps the usage count so the device can never runtime-suspend
      # *and* calls `rpm_resume()`, which also rescues a panel that already
      # suspended before udev got here. `power/control = "on"`
      # (`pm_runtime_forbid()`) is the belt-and-braces equivalent.
      #
      # Both pins are released again by `mahua-panel-pm-release` once stage 2
      # owns the panel -- see the comment on that unit.
      services.udev.rules = ''
        ACTION=="add|bind", SUBSYSTEM=="dp-aux", DRIVER=="samsung_atana33xc20", ATTR{power/autosuspend_delay_ms}="-1", ATTR{power/control}="on"
      '';

      # `systemd-udev-settle.service` is an optional upstream unit (it lives in
      # `${systemd}/example/systemd/system/`), so it has to be pulled in
      # explicitly before `mahua-panel-pm` can order itself after it.
      systemd.additionalUpstreamUnits = [ "systemd-udev-settle.service" ];

      # Belt and suspenders for the udev rule above: re-assert the runtime-PM
      # pins once the initrd udev queue has drained, and make sure the DP AUX
      # backlight is never left at 0 (patch `0011` clamps a *zero probed* level
      # to half max because the TCON blanks permanently on a 0 level).
      systemd.services.mahua-panel-pm = {
        description = "Pin the ATNA40CT03-0 eDP panel runtime PM for stage 1";
        wantedBy = [ "initrd.target" ];
        wants = [ "systemd-udev-settle.service" ];
        after = [ "systemd-udev-settle.service" ];
        # Run inside `sysinit.target`, i.e. before the LUKS/FIDO2 prompt is
        # drawn, rather than after it.
        before = [ "sysinit.target" ];
        unitConfig.DefaultDependencies = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          # No `set -e` games: a missing device must never fail the unit.
          for dev in /sys/bus/dp-aux/devices/*; do
            [ -e "$dev/driver" ] || continue
            [ "$(basename "$(readlink -f "$dev/driver")")" = samsung_atana33xc20 ] || continue
            printf '%s\n' -1 > "$dev/power/autosuspend_delay_ms" || true
            printf '%s\n' on > "$dev/power/control" || true
          done

          for bl in /sys/class/backlight/*; do
            [ -e "$bl/max_brightness" ] || continue
            cur=$(cat "$bl/brightness") || continue
            # Never clobber a level the user (or the firmware) already set.
            [ "$cur" = 0 ] || continue
            max=$(cat "$bl/max_brightness") || continue
            [ "$max" -gt 0 ] || continue
            printf '%s\n' $((max / 2)) > "$bl/brightness" || true
          done
        '';
      };
    };

    kernelPackages = pkgs.linuxPackages_mahua;

    # Hardware-verified Kalambo / Mahua bring-up parameters:
    # - clk/pd/regulator_ignore_unused: boot-time only; keep UEFI-enabled rails/clocks alive
    # - nokaslr + efi=novamap: required for Qualcomm EL2 UEFI stub on Lenovo 83QR
    # - arm-smmu.disable_bypass=0: preserve UEFI SMMU bypass mappings until drivers attach
    # - mem_sleep_default=s2idle: prevents `echo mem` from entering PSCI SYSTEM_SUSPEND (deep)
    # - modprobe.blacklist=qcom_iris: prevents video/iris coldplug hangs. qcom_camss is
    #   no longer blacklisted: the SoC-level camera nodes now come from
    #   dt/camera-soc-overlay.dts, and the driver's own probe path is safe without a
    #   sensor (no "top" reg -> no register access in camss_read_version(), and
    #   camss_parse_ports() skips endpoints whose PHY has no sensor attached).
    # - firmware_class.path: optional override dir for un-packaged 83QR blobs;
    #   everything vendored in hosts/yogabook/firmware/ is already in /lib/firmware
    # - fw_devlink.sync_state=timeout: `fw_devlink.sync_state()` at the end of
    #   driver_init() walks every consumer link, and `1dfa000.crypto` never
    #   probes, so the wait used to stall there and the last sync_state()
    #   consumers never ran: `icc_sync_state()` never voted, leaving the DDR /
    #   LLCC / NoC interconnect BCMs floored at INT_MAX bandwidth (a permanent
    #   power cost on this board). `timeout` gives up instead of blocking
    #   on that link forever, so the remaining sync_state() callbacks run.
    # - msm.psr_enabled=1 is deliberately NOT here: eDP Panel Self-Refresh on
    #   this panel (ATNA40CT03-0) makes the screen flash on/off continuously,
    #   even on a text console. `drm_self_refresh_helper_entry_work` enters
    #   self-refresh (`driver disabled vblank in self-refresh`) and the exit
    #   path then hits `WARNING: drm_atomic_helper.c:1302 at
    #   drm_atomic_helper_commit_crtc_disable`; the panel blanks and relights
    #   on every cycle. Must stay disabled -- do not re-add it (see BRINGUP.md).
    # - pcie_aspm.policy=powersupersave: push L0s as well as L1/L1SS on both
    #   links. `qcom_pcie_clear_aspm_l0s()` clears the L0s capability on the
    #   root ports, so this mainly documents the intent; it is harmless when the
    #   endpoint has no L0s and is reverted by deleting one word here.
    kernelParams = [
      "clk_ignore_unused"
      "pd_ignore_unused"
      "regulator_ignore_unused"
      "nokaslr"
      "efi=novamap"
      "arm-smmu.disable_bypass=0"
      "mem_sleep_default=s2idle"
      # Logs which IRQ aborted / woke the s2idle entry in the journal.
      "pm_debug_messages"
      "console=tty0"
      "console=tty1"
      "fbcon=font:TER16x32"
      "modprobe.blacklist=qcom_iris"
      "firmware_class.path=/var/lib/mahua-firmware"
      "fw_devlink.sync_state=timeout"
      "pcie_aspm.policy=powersupersave"
      # A kernel oops must reach the ramoops console/record zones instead of
      # leaving a wedged console. `oops=panic` is the parameter the kernel
      # actually parses (there is no `panic_on_oops=` cmdline option: only the
      # `panic_on_oops` sysctl and CONFIG_PANIC_ON_OOPS exist, so the old
      # `panic_on_oops=1` here was silently ignored). An oops therefore dumps
      # and panics, and `panic=10` reboots 10 s later so the next boot can read
      # /sys/fs/pstore/.
      "oops=panic"
      "panic=10"
      # Without this, `printk: Suspending console(s)` mutes every console for
      # the whole s2idle suspend/resume window -- the same window in which the
      # xHCI/SMMU/RPMH resets happen -- so `console [ramoops-1]` records
      # nothing for it and the crash is unreconstructable after the warm reset.
      "no_console_suspend"
    ];

    # NixOS emits `loglevel=$consoleLogLevel` in kernelParams (and
    # kernel.printk) from this option; the default is 4. A message reaches a
    # console when its level is `< consoleLogLevel`, so 7 admits KERN_INFO (6)
    # as well: the suspend/resume breadcrumbs (`PM: suspend entry (s2idle)`,
    # `PM: suspend of devices complete`) are KERN_INFO, and they are what makes
    # the `console [ramoops-1]` zone useful after a crash-triggered reboot.
    # 3 kept KERN_ERR and above only, which suppressed exactly those lines
    # (KERN_DEBUG (7) stays off the console). The cost is that the benign
    # boot-time `qcom-apm ... 1001021` timeout (KERN_WARNING) is printed on
    # /dev/tty1 over the console; every message is in dmesg/journalctl anyway.
    consoleLogLevel = 7;

    # Ensure qrtr-mhi loads before ath12k_wifi7 so WCN7850 WiFi 7 initializes reliably
    kernelModules = [
      "qrtr_mhi"
      "ath12k_wifi7"
      # V4L2 compatibility node for the libcamera-only ov08x40 (see the
      # `boot.extraModulePackages` / `extraModprobeConfig` entries above).
      "v4l2loopback"
    ];

    # Idle power sysctls: disable the periodic PMU NMI watchdog across all
    # cores and lengthen dirty writeback (5 s -> 15 s) so NVMe APST stays in
    # deeper power states longer.
    kernel.sysctl = {
      "kernel.nmi_watchdog" = 0;
      "vm.dirty_writeback_centisecs" = 1500;
    };

    # Camera stack probe ordering. `camcc_glymur` is the GDSC + clock provider
    # for every camera node in dt/camera-soc-overlay.dts, and the three camera
    # drivers below all attach through dev_pm_domain_attach() -> genpd.
    #
    # That path is *terminal* when the provider is missing:
    # __genpd_dev_pm_attach() falls back to driver_deferred_probe_check_state(),
    # which with CONFIG_DRIVER_DEFERRED_PROBE_TIMEOUT = 0 returns -ETIMEDOUT
    # (not -EPROBE_DEFER) once initcalls are done, and the device is never
    # retried. Observed live as
    #   i2c-qcom-cci ac15000.cci: deferred probe timeout, ignoring dependency
    #   i2c-qcom-cci ac15000.cci: probe with driver i2c-qcom-cci failed with error -110
    # ~1.7 ms later, with no message from the driver itself — i.e. -110 from
    # genpd, not from cci_reset() (which would print "CCI reset timeout" and
    # block 100 ms). `fw_devlink.sync_state=timeout` (see kernelParams above)
    # makes it reachable: its deferred-probe-timeout work calls
    # fw_devlink_drivers_done(), which drops the supplier links of devices that
    # have no driver yet, so udev coldplugging i2c_qcom_cci before
    # camcc_glymur is no longer ordered behind it.
    #
    # `pre:` softdeps make the ordering explicit regardless of which of the
    # three udev modprobes runs first. Camera-only, no kernel/Mesa rebuild.
    #
    # No softdep is needed for `ov08x40` / `qcom_pm8008`: the sensor node now
    # takes `dovdd`/`avdd`/`dvdd` from the PM8010 regulator nodes, and the
    # regulator core returns a plain -EPROBE_DEFER (it does *not* go through
    # driver_deferred_probe_check_state()), so the sensor is retried as soon as
    # the `qcom-pm8008` module registers LDO2/LDO4/LDO7. Adding one here would
    # only duplicate that.
    extraModprobeConfig = ''
      softdep i2c_qcom_cci pre: camcc_glymur
      softdep phy_qcom_mipi_csi2 pre: camcc_glymur
      softdep qcom_camss pre: camcc_glymur

      # V4L2 compatibility node at /dev/video20, fed on demand by
      # `mahua-camera-v4l2-relay` (see the systemd.user.services entry). The
      # label is what V4L2 consumers show as the camera name; the device is
      # hidden from PipeWire itself by `50-mahua-camera.conf` so the relay
      # cannot pick up its own output.
      options v4l2loopback exclusive_caps=1 video_nr=20 card_label="Built-in Camera"
    '';

    blacklistedKernelModules = [
      "qcom_iris"
    ];
  };

  boot.loader = {
    grub = {
      enable = true;
      efiSupport = true;
      efiInstallAsRemovable = true;
      copyKernels = true;
      device = "nodev";
      # Per-generation hashed DTB staging (grubVersionedDtb, top of this file).
      #
      # A single shared `/boot/dtbs/qcom/<dtb>` (the previous
      # `extraFiles` + `extraPerEntryConfig` approach) meant every menu entry
      # loaded the same file, and every rebuild silently replaced the DTB that
      # already-installed generations boot with -- so booting gen 38 after a
      # gen 42 rebuild handed the old kernel a new device tree.
      #
      # Instead this runs after install-grub.pl (same `set -e` shell, so a
      # failure aborts the switch) and, for every NixOS menu entry, copies that
      # generation's own `/nix/store/<gen>/dtbs/qcom/<dtb>` to
      # `/boot/dtbs/<32-char-store-hash>-<basename>` and rewrites the entry to
      # `devicetree <prefix>/dtbs/<hash>-<basename>` right after its `initrd`
      # line. <prefix> is copied verbatim from the entry's `linux` line
      # (`($drive1)`, or `($drive1)/boot` if /boot were a directory instead of
      # its own filesystem) -- `@bootRoot@` is unusable here because
      # install-grub.pl substitutes it only for the default entry and leaves it
      # literal in the submenu generations. The store hash comes from the
      # resolved DTB (`.../dtbs` symlinks to the kernel's device-tree-overlays
      # output), so generations whose DTB is unchanged share one file.
      #
      # It is idempotent and conservative: existing hashed DTBs are never
      # overwritten, stale `devicetree` lines inside NixOS entries are replaced
      # rather than duplicated, non-NixOS entries (Reboot/Poweroff) are left
      # untouched, unreferenced hashed DTBs are garbage-collected, and
      # `/boot/dtbs/qcom/` plus every unhashed file is never touched.
      extraInstallCommands = "${pkgs.python3}/bin/python3 ${grubVersionedDtb} ${config.hardware.deviceTree.name}";
      extraEntries = ''
        menuentry "Reboot" {
            reboot
        }
        menuentry "Poweroff" {
            halt
        }
      '';
    };
    efi = {
      # efi=novamap disables UEFI runtime NVRAM writes on Qualcomm EL2
      canTouchEfiVariables = false;
    };
    # modules/core.nix sets 3 for both hosts; `mkForce` keeps that default on
    # jane-pc while giving yogabook room to fall back through bring-up
    # generations. `copyKernels` deduplicates by kernel/initrd store path, so the
    # shared 70.6 MiB `Image` is stored once and each extra generation costs at
    # most its ~27.1 MiB initrd (8 x 27.1 + 70.6 ~= 287 MiB of the 786 MiB free).
    grub.configurationLimit = lib.mkForce 8;
  };

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  networking.hostName = "yogabook";
  # MAC randomization stays off (`wifi.scanRandMacAddress = false`) — that is the
  # setting ath12k timeouts on scans were traced to — while Wi-Fi power save is
  # now on: `wcn7850 hw2.0` declares `.supports_sta_ps = true`
  # (`drivers/net/wireless/ath/ath12k/wifi7/hw.c`), so
  # `ath12k_mac_bss_info_changed()` handles `BSS_CHANGED_PS` via
  # `ath12k_mac_vif_setup_ps()` + the sticky-DTIM WMI param, i.e. the firmware
  # really dozes between DTIMs instead of keeping the RX path hot.
  # NetworkManager emits `wifi.powersave=3` for this. The two knobs are
  # independent; if scans ever time out again, revert this one first.
  networking.networkmanager = {
    enable = true;
    wifi.scanRandMacAddress = false;
    wifi.powersave = true;
  };

  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  services = {
    upower = {
      enable = true;
      # 83QR firmware never survives a full battery drain: power off instead of
      # a hibernate attempt (no swap-backed hibernation on this board).
      criticalPowerAction = "PowerOff";
    };
    logind = {
      settings.Login = {
        # Lid close never sleeps: lock + pause all media + panel DPMS off (the
        # Hyprland `switch:on:` bind in modules/hyprland-home.nix) and hypridle
        # runs lock_cmd on logind's Lock signal.
        HandleLidSwitch = "lock";
        HandleLidSwitchExternalPower = "lock";
        HandleLidSwitchDocked = "ignore";
        # Short press suspends (hypridle's before_sleep_cmd locks first), hold
        # powers off. Ignore user-app sleep inhibitors (e.g. T3 Code's block
        # lock) on explicit physical power-button presses.
        HandlePowerKey = "suspend";
        HandlePowerKeyLongPress = "poweroff";
        PowerKeyIgnoreInhibited = "yes";
      };
    };
  };

  programs.zsh.enable = true;

  users.users.jane = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "input"
      "networkmanager"
      "audio"
      "video"
      "libvirtd"
    ];
    shell = pkgs.zsh;
  };

  environment.systemPackages = with pkgs; [
    alsa-utils
    dconf
    adwaita-icon-theme
    alsa-lib
    appimage-run
    brightnessctl
    openssh

    # Camera verification (`cam -l`, `media-ctl -p`, `v4l2-ctl --list-devices`)
    # plus `i2ctransfer` for the PM8010/OV08X40 bring-up checks in
    # hosts/yogabook/BRINGUP.md §9.
    libcamera
    v4l-utils
    i2c-tools
  ];

  # WirePlumber ALSA policy for the ADSP `q6apm` card (`hw:0,0` playback +
  # `hw:0,1` capture on the same card).
  #
  # Idle suspend is deliberately LEFT ON (PipeWire's default 5 s). An earlier
  # generation disabled it (`node.pause-on-idle = false` +
  # `session.suspend-timeout-seconds = 0`) to avoid `q6apm` graph teardown churn
  # (H1 in BRINGUP.md), but a live A/B test showed that costs ~0.7-1.1 W of idle
  # ADSP power: with the graph kept hot the DSP burns ADSP IRQs continuously,
  # while letting the card suspend after 5 s of silence cut those IRQs by 98.7%
  # with zero `q6apm-dai ... -16` / `qcom-apm ... CMD timeout` / `-110` events
  # under the dynamic quantum (`92-dynamic-quantum`, default 1024 in
  # modules/audio.nix). If the `-16` -> `-110` wedge ever comes back on
  # pause/resume, re-adding the two props is the one-line mitigation.
  #
  # `session.dont-restore-off-profile` is a *device* property read by
  # `scripts/device/state-profile.lua` in the `find-stored-profile` hook (not a
  # `wireplumber.settings` key): if the persisted `default-profile` state is an
  # `off` profile, WirePlumber keeps the card off on every boot instead of
  # falling back to the default profile (this bit the internal DMICs once and
  # must stay).
  services.pipewire.wireplumber.extraConfig."51-mahua-audio" = {
    "monitor.alsa.rules" = [
      {
        matches = [
          { "device.name" = "~alsa_card.*"; }
        ];
        actions = {
          update-props = {
            "session.dont-restore-off-profile" = true;
          };
        };
      }
    ];
  };

  # Camera monitoring lives in its own WirePlumber instance
  # (`wireplumber-camera.service`, see below), so the main instance must not
  # also open v4l2/libcamera: drop `hardware.video-capture` from the `main`
  # profile. `main` keeps `hardware.audio` + `hardware.bluetooth` + policy, so
  # a camera-shutter restart can no longer drop Bluetooth audio or re-probe
  # ALSA/ADSP. This fragment only touches `main`; the built-in `video-capture`
  # profile (`base` + `hardware.video-capture`) is untouched and is exactly
  # what the split instance loads.
  services.pipewire.wireplumber.extraConfig."52-mahua-split-camera" = {
    "wireplumber.profiles" = {
      main = {
        "hardware.video-capture" = "disabled";
      };
    };
  };

  environment.sessionVariables.ALSA_CONFIG_UCM2 = "${pkgs.alsa-ucm-conf-mahua}/share/alsa/ucm2";
  systemd.user.services = {
    pipewire.environment.ALSA_CONFIG_UCM2 = "${pkgs.alsa-ucm-conf-mahua}/share/alsa/ucm2";
    wireplumber.environment.ALSA_CONFIG_UCM2 = "${pkgs.alsa-ucm-conf-mahua}/share/alsa/ucm2";

    # Split camera-only WirePlumber: `-p video-capture` loads just `base` +
    # `hardware.video-capture` (monitor.v4l2 + monitor.libcamera) — no policy,
    # no metadata, no ALSA/bluez monitor, so nothing here owns Bluetooth or
    # audio. `mahua-camera-shutter` restarts only this unit.
    #
    # Lifecycle mirrors `wireplumber.service`: socket-activated PipeWire pulls
    # it in (WantedBy), it dies with PipeWire (BindsTo) and restarts with it
    # (PartOf). The hardening set is copied from the packaged unit and is safe
    # for libcamera/v4l2 because `main` already ran the same monitors under it
    # before this split. The audio-only environment of `wireplumber.service`
    # (ALSA_CONFIG_UCM2/LV2_PATH/LADSPA_PATH) is deliberately NOT copied.
    #
    # XDG_DATA_DIRS is set explicitly (WirePlumber 0.5 reads `wireplumber.conf`
    # and then every `share/wireplumber/wireplumber.conf.d/*.conf` fragment from
    # it; verified against the 0.5.19 binary and by loading the fragment with
    # `wp_base_dirs_find_file` at WIREPLUMBER_DEBUG=4) to exactly two entries:
    #   * `wireplumberCameraConfig` -> `50-mahua-camera.conf`, which hides the 16
    #     raw CAMSS nodes and the v4l2loopback device and names the ov08x40 node
    #     "Built-in Camera";
    #   * `${pkgs.wireplumber}/share` -> the packaged `wireplumber.conf` +
    #     `scripts/` (also compiled in, listed for clarity).
    # `wireplumber-configs` is deliberately absent: its `51-mahua-audio`,
    # `51-bluez-a2dp-only` and `52-mahua-split-camera` fragments only tune
    # ALSA/bluez/`main`, and `52-mahua-split-camera` would disable
    # `hardware.video-capture` in this very instance.
    #
    # `StartLimitIntervalSec = 0` disables systemd's start rate limit for this
    # unit: the privacy shutter restarts it on every slider edge, and the
    # daemon deliberately has no cooldown, so the default 5-starts-in-10s budget
    # would otherwise leave the unit failed.
    wireplumber-camera = {
      description = "WirePlumber camera session manager (v4l2 + libcamera)";
      wantedBy = [ "pipewire.service" ];
      bindsTo = [ "pipewire.service" ];
      after = [ "pipewire.service" ];
      partOf = [ "pipewire.service" ];
      environment.XDG_DATA_DIRS = "${wireplumberCameraConfig}/share:${pkgs.wireplumber}/share";
      unitConfig.StartLimitIntervalSec = 0;
      serviceConfig = {
        Type = "simple";
        ExecStart = "${pkgs.wireplumber}/bin/wireplumber -p video-capture";
        Restart = "on-failure";
        Slice = "session.slice";
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        NoNewPrivileges = true;
        SystemCallArchitectures = "native";
        # Same filter as the packaged unit, on one line: `@system-service` plus
        # `mincore` (libcamera's buffer mapping).
        SystemCallFilter = "@system-service mincore";
      };
    };

    # Universal V4L2 compatibility for the libcamera-only sensor.
    #
    # The ov08x40 is exposed through libcamera (PipeWire) only: there is no
    # `/dev/videoN` capture node for it, so V4L2-only consumers (Zoom, Slack,
    # Electron, `ffmpeg -f v4l2`, ...) cannot see the camera at all. This relay
    # republishes it as `/dev/video20` (`v4l2loopback`, card label "Built-in
    # Camera") by pulling the libcamera node from PipeWire with `pipewiresrc`
    # and pushing it into `v4l2sink`.
    #
    # It is on-demand, not always-on: `v4l2-relayd` subscribes to
    # `V4L2_EVENT_PRI_CLIENT_USAGE` on the loopback device and only sets its
    # *input* pipeline (the `pipewiresrc` side) to PLAYING while at least one
    # V4L2 client holds `/dev/video20` open. With no consumer the input pipeline
    # is NULL, so nothing is subscribed in PipeWire, libcamera never streams and
    # the relay costs 0% CPU with the camera physically off; the output pipeline
    # only plays a two-frame black "splash" and then idles. Verified against
    # v4l2-relayd 0.2.0's `main()`/`v4l2sink_event_callback()`.
    #
    # `target-object` is the libcamera node name from WirePlumber's
    # `monitors/libcamera/name-node.lua` (`libcamera_input.` + the sanitised
    # `/dev/media0` device name, i.e. the DT path), so the relay always follows
    # the built-in sensor and never the external USB webcam that the default
    # session policy would otherwise prefer. The node only exists while the
    # sensor is bound, which is why `mahua-camera-shutter` stops this unit
    # before unbinding and restarts it after rebinding.
    #
    # `GST_PLUGIN_SYSTEM_PATH_1_0` + `GST_PLUGIN_SCANNER_1_0` are set by hand:
    # a systemd unit gets none of the `gst_all_1` setup hooks, and
    # `libgstpipewire.so` (pipewiresrc) ships with PipeWire, not GStreamer.
    # `pipewiresrc`/`videoconvert`/`v4l2sink`/`videotestsrc`/`imagefreeze`
    # were all verified present in these paths with `gst-inspect-1.0`.
    mahua-camera-v4l2-relay = {
      description = "Relay the PipeWire camera to /dev/video20 (V4L2 compatibility)";
      wantedBy = [ "wireplumber-camera.service" ];
      after = [
        "pipewire.service"
        "wireplumber-camera.service"
      ];
      bindsTo = [ "pipewire.service" ];
      partOf = [ "pipewire.service" ];
      unitConfig.StartLimitIntervalSec = 0;
      serviceConfig = {
        Type = "simple";
        ExecStart =
          "${pkgs.v4l2-relayd}/bin/v4l2-relayd "
          + "-i 'pipewiresrc target-object=libcamera_input._base_soc_0_cci_ac16000_i2c-bus_1_camera_10"
          + " ! videoconvert"
          + " ! video/x-raw,format=YUY2,width=1280,height=720,framerate=30/1' "
          + "-o 'appsrc name=appsrc caps=video/x-raw,format=YUY2,width=1280,height=720,framerate=30/1"
          + " ! videoconvert ! v4l2sink name=v4l2sink device=/dev/video20' "
          + "-s 'videotestsrc num-buffers=1 pattern=black ! videoconvert"
          + " ! video/x-raw,format=YUY2,width=1280,height=720,framerate=30/1"
          + " ! imagefreeze num-buffers=2'";
        # v4l2-relayd exits on any output-pipeline error (e.g. /dev/video20 not
        # there yet because modprobe lost a race at boot); StartLimitIntervalSec
        # = 0 keeps those routine restarts from tripping the start limit.
        Restart = "always";
        RestartSec = 1;
        Slice = "session.slice";
        # NoNewPrivileges only: the relay needs the PipeWire socket
        # (XDG_RUNTIME_DIR) and read/write access to /dev/video20, and
        # GStreamer's plugin scanner is exec'd, so the wireplumber-camera
        # hardening set (MemoryDenyWriteExecute, SystemCallFilter) is not
        # reused here.
        NoNewPrivileges = true;
      };
      environment = {
        # `gstreamer.out` explicitly: the package's default output is `bin`
        # (bin/ + share/ only), while `coreelements` lives in `lib/gstreamer-1.0`
        # of the `out` output. Same selection as nixpkgs' own
        # `services.v4l2-relayd` module.
        GST_PLUGIN_SYSTEM_PATH_1_0 = lib.makeSearchPath "lib/gstreamer-1.0" [
          pkgs.gst_all_1.gstreamer.out
          pkgs.gst_all_1.gst-plugins-base
          pkgs.gst_all_1.gst-plugins-good
          pkgs.pipewire
        ];
        GST_PLUGIN_SCANNER_1_0 = "${pkgs.gst_all_1.gstreamer.out}/libexec/gstreamer-1.0/gst-plugin-scanner";
      };
    };
  };

  networking.firewall.enable = false;

  # s2idle only: `deep` (PSCI SYSTEM_SUSPEND) is unsupported on Mahua and the
  # cmdline pins mem_sleep_default=s2idle. `SuspendState = "freeze"` forces
  # s2idle unconditionally (systemd 262 removed `SuspendMode=`).
  systemd.sleep.settings.Sleep = {
    SuspendState = "freeze";
  };

  # 16 GiB RAM: zram keeps the laptop responsive without a swap partition
  # (swapDevices = [ ] in hardware-configuration.nix).
  zramSwap.enable = true;

  # schedutil asks the SCMI perf domain for a new OPP at most every
  # `rate_limit_us`; the driver's default is 45 us, i.e. it re-evaluates on
  # essentially every utilization update (~thousands of SCMI mailbox round
  # trips/s under load). 1000 us (1 ms) is still far below the scheduler tick and
  # invisible in latency, while collapsing those requests by >20x.
  #
  # tmpfiles and not a service: `CONFIG_ARM_SCMI_CPUFREQ=y` (checked in
  # /proc/config.gz) means `scmi_cpufreq` is built into the Image, so `policy0`
  # and its `schedutil/` tunables exist before `systemd-tmpfiles-setup` runs —
  # no module-load ordering to wait on. `w-` (write, ignore failure) is what
  # tmpfiles.d(5) documents for API filesystems such as /sys and /proc.
  systemd.tmpfiles.rules = [
    "w- /sys/devices/system/cpu/cpufreq/policy0/schedutil/rate_limit_us - - - - 1000"
  ];

  # Brave managed policy for lower browser-open idle draw: suspend inactive
  # background tabs (Memory Saver) so they stop firing JS timers, and keep
  # background apps / metrics off while leaving foreground scrolling at 60 Hz.
  environment.etc."brave/policies/managed/mahua-power.json".text = builtins.toJSON {
    HighEfficiencyModeEnabled = true;
    BackgroundModeEnabled = false;
    MetricsReportingEnabled = false;
  };

  # Dynamic AC vs battery CPU/GPU turbo cap for browser-open idle efficiency.
  # On battery, browser/Electron micro-bursts otherwise spike schedutil to
  # 4.03 GHz (high Vdd cliff) and GPU devfreq to 915 MHz. Capping battery to
  # 2.21 GHz CPU + 4 ms schedutil rate limit + 572 MHz GPU keeps 60 Hz browsing
  # snappy while cutting bursty idle draw; plugging AC restores full clocks.
  systemd.services.mahua-power-profile = {
    description = "Switch CPU/GPU frequency caps between AC and battery";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-tmpfiles-setup.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = false;
    };
    script = ''
      on_ac=0
      for ps in qcom-battmgr-ac qcom-battmgr-usb qcom-battmgr-wls; do
        f="/sys/class/power_supply/$ps/online"
        if [ -r "$f" ] && [ "$(cat "$f")" = "1" ]; then
          on_ac=1
          break
        fi
      done

      if [ "$on_ac" = "1" ]; then
        cpu_max=4032000
        rate_limit=1000
        gpu_max=915000000
      else
        cpu_max=2208000
        rate_limit=4000
        gpu_max=572000000
      fi

      [ -w /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq ] && \
        printf '%s\n' "$cpu_max" > /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq || true
      [ -w /sys/devices/system/cpu/cpufreq/policy0/schedutil/rate_limit_us ] && \
        printf '%s\n' "$rate_limit" > /sys/devices/system/cpu/cpufreq/policy0/schedutil/rate_limit_us || true
      [ -w /sys/class/devfreq/3d00000.gpu/max_freq ] && \
        printf '%s\n' "$gpu_max" > /sys/class/devfreq/3d00000.gpu/max_freq || true
    '';
  };

  # power_supply_register_no_ws() emits the udev add uevent before calling
  # device_init_wakeup(), so disabling batt/wls wakeups via udev is racy.
  # Keep qcom-battmgr-ac and qcom-battmgr-usb enabled for charger-plug wake.
  systemd.services.mahua-wakeup-sources = {
    description = "Disable spurious power_supply wakeup sources on Lenovo 83QR";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-udev-settle.service" ];
    wants = [ "systemd-udev-settle.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for ps in qcom-battmgr-bat qcom-battmgr-wls; do
        f="/sys/class/power_supply/$ps/power/wakeup"
        if [ -w "$f" ]; then
          echo disabled > "$f"
        fi
      done
    '';
  };

  # ── Camera rail power: DT regulators, no userspace unit ─────────────────
  # The OV08X40's three rails are LDO7 / LDO4 / LDO2 of the "Leica #0"
  # camera companion PMIC (PM8010 on b94000.i2c @ 0x08) and are now a real
  # DT regulator set: `pmic@8` + `regulators` in dt/camera-soc-overlay.dts,
  # bound by `qcom,pm8008` through the IRQ-less `qcom,pm8010` compatible
  # (pkgs/linux-mahua/patches/0015-mfd-qcom-pm8008-support-irq-less-pm8010).
  # The sensor's own devm_regulator_bulk_get() does the sequencing, so the
  # former `mahua-camera-pmic` i2ctransfer unit is gone.

  # ── Camera privacy shutter: bind/unbind ov08x40 on the slider ───────────
  # The 83QR shutter slider is a gpio-keys switch (SW_CAMERA_LENS_COVER), so
  # the sensor is kept unbound while it is closed and rebound when it opens.
  # The daemon discovers the evdev node (by the gpio-keys label or by the
  # capability bit) and the I2C client (by driver name) at run time, applies
  # the current state immediately, then blocks on the evdev node.
  #
  # Each change touches only the split camera units (see the
  # systemd.user.services block above): closing stops
  # `mahua-camera-v4l2-relay` + `wireplumber-camera` (so /dev/media0 and the
  # v4l-subdevs are closed before the sensor is unbound), unbinds ov08x40 and
  # starts `wireplumber-camera` again for external USB UVC webcams; opening
  # binds ov08x40, waits for the v4l-subdev, then restarts both units. The main
  # `wireplumber.service` is never touched, so the privacy switch cannot drop
  # Bluetooth audio or re-probe ALSA/ADSP.
  systemd.services.mahua-camera-shutter = {
    description = "Bind/unbind the OV08X40 camera around the 83QR privacy shutter";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-udev-settle.service" ];
    serviceConfig = {
      ExecStart = "${pkgs.python3}/bin/python3 ${mahuaCameraShutter}";
      Restart = "on-failure";
      RestartSec = 2;
    };
    path = [ pkgs.systemd ];
  };

  # ── s2idle sleep quirks: unbind before suspend, rebind after resume ─────
  # Two devices break s2idle resume on 83QR:
  #   * ath12k_wifi7_pci (WCN7850 Wi-Fi) hangs in its `suspend_late` MHI
  #     callback, so the driver is unbound before suspend and probed fresh on
  #     resume.
  #   * xhci-hcd keeps its command/event rings armed across the idle entry and
  #     DMAs into freed buffers on resume: `arm-smmu 15000000.iommu` logs
  #     `Unhandled context fault ... SID=0x1420` (0x1420 is `usb@a600000`, the
  #     USB-C DRD port) and the controller comes back dead ("WARNING: Host
  #     System Error", "hub failed to enable device, error -108"), losing every
  #     device on it.
  #
  # `xhci-hcd` is unbound rather than its `dwc3-qcom` parent: `usb_remove_hcd()`
  # halts the controller and frees all of its rings/DMA buffers, while the
  # `dwc3` core, the QMP combo PHYs (`fd5000`/`fde000`/`88e1000`) and the
  # `usb_role_switch` stay up — those PHYs are shared with `pmic_glink_altmode`
  # for USB-C DP altmode/PD, which a `dwc3-qcom` unbind would power down and
  # re-initialise.
  #
  # Devices are discovered at run time: `xhci-hcd.N.auto` instance numbers are
  # probe-order dependent and change between boots.
  systemd.services.mahua-sleep-quirks = {
    description = "Unbind ath12k and USB host controllers around s2idle";
    wantedBy = [ "sleep.target" ];
    before = [ "sleep.target" ];
    restartIfChanged = false;
    unitConfig.StopWhenUnneeded = true;
    path = [ pkgs.kmod ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      # Runs on resume when sleep.target stops, and also if ExecStart fails
      # mid-way so partially unbound devices are still rebound.
      ExecStopPost = pkgs.writeShellScript "mahua-sleep-quirks-resume" ''
        # Intentionally no `set -e`: one failing bind must not skip the
        # remaining USB controllers or strand Wi-Fi.
        # USB first: a still-unbound xHCI is the one that faults the SMMU on
        # the *next* idle entry.
        state=/run/mahua-sleep-quirks

        if [ -f "$state/usb" ]; then
          while read -r name; do
            [ -n "$name" ] || continue
            [ -e "/sys/bus/platform/devices/$name" ] || continue
            # Skip anything the kernel already bound again.
            if [ ! -e "/sys/bus/platform/devices/$name/driver" ]; then
              if ! printf '%s\n' "$name" > /sys/bus/platform/drivers/xhci-hcd/bind; then
                echo "mahua-sleep-quirks: failed to rebind $name" >&2
              fi
            fi
          done < "$state/usb"
        fi

        if [ -f "$state/ath12k" ]; then
          # The driver directory only disappears if the module was unloaded.
          if [ ! -d /sys/bus/pci/drivers/ath12k_wifi7_pci ]; then
            modprobe -a qrtr_mhi ath12k_wifi7 || true
          fi
          while read -r slot; do
            [ -n "$slot" ] || continue
            [ -e "/sys/bus/pci/devices/$slot" ] || continue
            if [ ! -e "/sys/bus/pci/devices/$slot/driver" ]; then
              if ! printf '%s\n' "$slot" > /sys/bus/pci/drivers/ath12k_wifi7_pci/bind; then
                echo "mahua-sleep-quirks: failed to rebind ath12k $slot" >&2
              fi
            fi
          done < "$state/ath12k"
        fi

        rm -rf "$state"
      '';
    };
    script = ''
      state=/run/mahua-sleep-quirks
      rm -rf "$state"
      mkdir -p "$state"
      : > "$state/ath12k"
      : > "$state/usb"

      # WCN7850 Wi-Fi: `ath12k_wifi7_pci` binds PCI slot symlinks such as
      # `0004:01:00.0`; `bind`/`unbind`/`module`/`new_id` are plain files.
      wifi=/sys/bus/pci/drivers/ath12k_wifi7_pci
      for dev in "$wifi"/*; do
        [ -L "$dev" ] || continue
        slot=$(basename "$dev")
        case "$slot" in
          ????\:??\:??.?) ;;
          *) continue ;;
        esac
        printf '%s\n' "$slot" >> "$state/ath12k"
        if ! printf '%s\n' "$slot" > "$wifi/unbind"; then
          echo "mahua-sleep-quirks: failed to unbind ath12k $slot" >&2
        fi
      done

      # USB host controllers: every bound `xhci-hcd.N.auto`.
      usb=/sys/bus/platform/drivers/xhci-hcd
      for dev in "$usb"/xhci-hcd.*.auto; do
        [ -L "$dev" ] || continue
        name=$(basename "$dev")
        printf '%s\n' "$name" >> "$state/usb"
        if ! printf '%s\n' "$name" > "$usb/unbind"; then
          echo "mahua-sleep-quirks: failed to unbind $name" >&2
        fi
      done
    '';
  };

  # ── Release the stage-1 panel runtime-PM pin ─────────────────────────
  # `mahua-panel-pm` pins `power/autosuspend_delay_ms = -1` (+ `power/control =
  # "on"`) so the panel cannot autosuspend while stage 1 owns the console. That
  # pin MUST be dropped once stage 2 runs the real display stack, because
  # `atana33xc20_unprepare()` deliberately relies on
  # `pm_runtime_put_sync_suspend()` actually suspending:
  #   * `atana33xc20_disable()` lowers EL_ON3 and sets `el3_was_on = true`;
  #   * only `atana33xc20_suspend()` clears it (after powering off
  #     `VREG_EDP_3P3`);
  #   * `atana33xc20_enable()` does `WARN_ON(p->el3_was_on)` and returns `-EIO`,
  #     and the driver's own comment is "Once EL_ON3 drops we absolutely need a
  #     power cycle before the next enable or the backlight will never come on
  #     again".
  # With the pin still in place the usage count never reaches 0, so the first
  # DPMS off/on cycle (hypridle screen blank, lid close, VT switch) would leave
  # the OLED dark until reboot. Restore exactly the values
  # `atana33xc20_probe()` sets, as early in stage 2 as the device is guaranteed
  # to exist (it was created in stage 1 and survives switch-root).
  systemd.services.mahua-panel-pm-release = {
    description = "Release the stage-1 ATNA40CT03-0 panel runtime-PM pin";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for dev in /sys/bus/dp-aux/devices/*; do
        [ -e "$dev/driver" ] || continue
        [ "$(basename "$(readlink -f "$dev/driver")")" = samsung_atana33xc20 ] || continue
        printf '%s\n' 2000 > "$dev/power/autosuspend_delay_ms" || true
        printf '%s\n' auto > "$dev/power/control" || true
      done
    '';
  };

  system.stateVersion = "25.05";
}
