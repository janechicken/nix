# Voxtype voice-to-text dictation (Parakeet, ONNX build).
#
# Recording is driven by the compositor, not by evdev: `hotkey.enabled = false`
# and `modules/hyprland-home.nix` does push-to-talk with SUPER+D, running
# `voxtype record start` on press and `voxtype record stop` on release. Keeping
# the bindings in Hyprland means the evdev hotkey path (and its `input` group
# membership) is never used.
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
      # (Waybar/tray); push-to-talk itself only uses record start/stop.
      state_file = "auto";

      hotkey = {
        # Driven by Hyprland SUPER+D compositor bind
        enabled = false;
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
