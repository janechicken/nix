{
  config,
  inputs,
  pkgs,
  lib,
  ...
}:
{

  security.rtkit.enable = true;
  # Dynamic quantum instead of a pinned 128 frames: a fixed 128 makes every
  # graph re-run 375 times/s (48000/128) on an idle desktop, and each run wakes
  # the CPU out of idle. 1024 as the default is 46.9 wakeups/s (8x fewer) for
  # browsing/calls/video, which no one can hear the difference in. Because JACK
  # clients (REAPER) do not request a smaller buffer on their own and otherwise
  # inherit `default.clock.quantum`, `extraConfig.jack` sets `node.latency` to
  # 128/48000 so pro-audio clients pull the graph down to 128 frames while
  # normal desktop audio stays at 1024.
  services.pipewire.extraConfig.pipewire."92-dynamic-quantum" = {
    "context.properties" = {
      "default.clock.rate" = 48000;
      "default.clock.quantum" = 1024;
      "default.clock.min-quantum" = 128;
      "default.clock.max-quantum" = 2048;
    };
  };
  services.pipewire.extraConfig.jack."92-low-latency" = {
    "jack.properties" = {
      "node.latency" = "128/48000";
    };
  };
  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa.enable = true;
    alsa.support32Bit = pkgs.stdenv.hostPlatform.isx86_64;
    # `jack.enable` is deprecated: it puts PipeWire's libjack on the global
    # `LD_LIBRARY_PATH`. The JACK clients that need it (REAPER, qjackctl) get it
    # explicitly in modules/reaper.nix, and `pw-jack` is on PATH for anything
    # else (e.g. the `lsp-plugins-*-jack` standalone binaries).
  };

  # Keep Bluetooth headphones permanently on A2DP: dropping the HSP/HFP roles
  # removes the low-quality headset/microphone profiles altogether, and
  # disabling the autoswitch stops WirePlumber from moving the device to
  # headset mode whenever an application starts recording. Nothing is
  # auto-connected either (`bluez5.auto-connect = []`): a paired headset stays
  # off until it is connected explicitly (`bluetui`), so it cannot take the
  # desktop streams behind the user's back — that was what made a headset that
  # was merely powered on win over the built-in speaker, and it is also what
  # leaves `easyeffects_sink`/Waybar showing the wrong device's volume and mute.
  services.pipewire.wireplumber.extraConfig."51-bluez-a2dp-only" = {
    "wireplumber.settings" = {
      "bluetooth.autoswitch-to-headset-profile" = false;
    };
    "monitor.bluez.properties" = {
      "bluez5.roles" = [
        "a2dp_sink"
        "a2dp_source"
      ];
      "bluez5.hfphsp-backend" = "none";
    };
    "monitor.bluez.rules" = [
      {
        matches = [
          { "device.name" = "~bluez_card.*"; }
        ];
        # Empty: never connect an A2DP profile on its own (default is
        # `[ "a2dp_sink" ]`).
        actions.update-props."bluez5.auto-connect" = [ ];
      }
    ];
  };
  environment.variables = {
    LV2_PATH = "$HOME/.lv2:$HOME/.nix-profile/lib/lv2:/run/current-system/sw/lib/lv2";
  };
  security.pam.loginLimits = [
    {
      domain = "@audio";
      item = "memlock";
      type = "-";
      value = "unlimited";
    }
    {
      domain = "@audio";
      item = "rtprio";
      type = "-";
      value = "99";
    }
    {
      domain = "@audio";
      item = "nofile";
      type = "soft";
      value = "99999";
    }
    {
      domain = "@audio";
      item = "nofile";
      type = "hard";
      value = "99999";
    }
  ];
}
