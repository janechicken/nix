{
  config,
  inputs,
  pkgs,
  lib,
  ...
}:
{
  environment.systemPackages = with pkgs; [
    age-plugin-fido2-hmac
    yubikey-manager
    yubikey-personalization
    yubikey-agent
    pam_u2f
  ];
  # LUKS/FIDO2 lives here (not in the host configs) so both hosts unlock the
  # root volume the same way and can never drift apart; only the device path
  # stays per-host in hardware-configuration.nix.
  #
  #   fido2-device=auto  - systemd-cryptsetup probes for an enrolled FIDO2
  #                        token on its own (libsystemd-shared:
  #                        "No FIDO2 devices found."). With no token plugged
  #                        in it goes straight to the passphrase prompt: no
  #                        touch attempt, nothing to force-fail.
  #   token-timeout=2s   - crypttab(5): "how long to wait at most for
  #                        configured security devices to show up" (default
  #                        30s). Once it elapses, authentication via password
  #                        is attempted. This is what bounds the window with a
  #                        YubiKey inserted but not touched: after ~2s the
  #                        passphrase prompt appears on its own instead of the
  #                        user having to force-fail the token prompt.
  #
  # Verified in the built initrd's /etc/crypttab:
  #   cryptroot /dev/disk/by-uuid/... - fido2-device=auto,token-timeout=2s
  boot.initrd.luks.devices."cryptroot".crypttabExtraOpts = [
    "fido2-device=auto"
    "token-timeout=2s"
  ];

  # Host-independent relying-party ID so one registered credential works on both
  # hosts. Keys must be registered against the same values:
  #   pamu2fcfg -o pam://nixos-jane -i pam://nixos-jane
  # `control` stays at the default "sufficient", so an unplugged key or a missed
  # touch always falls through to the password prompt (zero lockout risk).
  security.pam.u2f.settings = {
    origin = "pam://nixos-jane";
    # Only consulted for credentials from pamu2fcfg <= 1.0.8; defaults to the
    # origin value otherwise. Kept equal to origin to match pamu2fcfg -i.
    appid = "pam://nixos-jane";
    # The mapping itself is written by modules/u2f-keys.nix (Home Manager). Pin
    # the path instead of relying on pam_u2f's $XDG_CONFIG_HOME / $HOME default:
    # the stack also runs inside `sudo`, where neither variable is guaranteed to
    # still point at jane's home.
    authfile = "${config.users.users.jane.home}/.config/Yubico/u2f_keys";
    cue = true;
    cue_prompt = "Please touch your YubiKey";
  };

  security.pam.services = {
    # TTY `login` stays password-only: pam_u2f is `sufficient`, so a successful
    # touch returns success right there and pam_unix never runs - PAM_AUTHTOK
    # stays unset, and pam_gnome_keyring (optional, part of the `unix-early`
    # block that nixpkgs emits when enableGnomeKeyring is set) then has no
    # password to unlock the login keyring with. The YubiKey still guards
    # `sudo` (below), `hyprlock` (modules/hyprland.nix) and LUKS/FIDO2
    # (boot.initrd.luks.devices in the host config).
    login.u2f.enable = false;
    sudo.u2f.enable = true;
  };
}
