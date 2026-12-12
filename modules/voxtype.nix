# Voxtype voice-to-text dictation (Parakeet, ONNX build).
#
# Push-to-talk is handled natively by voxtype's own evdev hotkey watcher on
# SUPER+D (`LEFTMETA + D`): `jane` is in the `input` group on both hosts, so
# the daemon reads the raw keyboard device and tracks press/release itself.
# That sidesteps the Hyprland `bind`/`bindr` modmask quirks, the fork/exec
# latency of spawning `voxtype record start|stop` per keypress, and Lua-side
# recording state drifting out of sync with the daemon.
#
# `modules/hyprland-home.nix` still keeps a single no-op `SUPER + D` bind, but
# only to swallow the keypress so it never leaks into the focused window.
# voxtype sees the key straight off evdev either way.
#
# `wayland.display` is deliberately left null. The user service is
# `PartOf`/`After` `graphical-session.target` and
# `wayland.windowManager.hyprland.systemd.enable = true` exports
# `WAYLAND_DISPLAY` there, so the daemon inherits the right socket instead of
# pinning a hard-coded `wayland-1` that breaks when Hyprland's is `wayland-0`.
# The `voxtype-onnx` wrapper already prefixes `dotool`, `wtype` and
# `wl-clipboard` onto PATH, so `output.mode = "type"` needs nothing extra here.
{ pkgs, ... }:

{
  services.voxtype = {
    enable = true;
    package = pkgs.voxtype-onnx;

    # Pulled at first start by `voxtype-model-loader.service`
    # (`voxtype setup --download --model ...`) into
    # `$XDG_DATA_HOME/voxtype/models/`.
    loadModels = [ "parakeet-tdt-0.6b-v2-int8" ];

    settings = {
      engine = "parakeet";

      # Written to `$XDG_RUNTIME_DIR/voxtype/state` for `voxtype status`
      # (Waybar/tray); push-to-talk is the daemon's own evdev watcher.
      state_file = "auto";

      hotkey = {
        enabled = true;
        # voxtype 1.1.1's `parse_key_name` is a hardcoded whitelist (lock,
        # media and F13-F24 keys only): `key = "D"` fails to resolve and, since
        # the Linux daemon does `create_listener(...)?`, it exits and
        # `Restart=on-failure` loops forever. Letter keys have to be given as a
        # prefixed kernel keycode instead — `EVTEST_32` is `KEY_D`, which the
        # daemon logs as `Listening for KEY_D (with modifiers: {KEY_LEFTMETA})`.
        key = "EVTEST_32";
        modifiers = [ "LEFTMETA" ];
        mode = "push_to_talk";
      };

      parakeet = {
        model = "parakeet-tdt-0.6b-v2-int8";
        model_type = "tdt";
      };

      vad = {
        enabled = true;
        # Energy VAD for parakeet (no extra whisper VAD model needed)
        backend = "auto";
        threshold = 0.5;
        min_speech_duration_ms = 100;
      };

      text = {
        filter_filler_words = true;
      };

      # `voxtype-onnx` in nixpkgs ships no GTK4/Quickshell OSD assets, so the
      # OSD supervisor logs a startup error and exits. The swaync notifications
      # below (`output.notification`) still give recording feedback.
      osd = {
        enabled = false;
      };

      output = {
        mode = "type";
        fallback_to_clipboard = true;
        notification = {
          on_recording_start = true;
          on_recording_stop = true;
          on_transcription = false;
          on_no_speech = true;
        };
      };
    };
  };
}
