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
  #                        token on its own instead of taking a /dev/hidraw
  #                        path.
  #   token-timeout=2s   - crypttab(5): "how long to wait at most for
  #                        configured security devices to show up" (default
  #                        30s). Once it elapses, authentication via password
  #                        is attempted. This bounds the window with a YubiKey
  #                        inserted but not touched: after ~2s the passphrase
  #                        prompt appears on its own. It does *not* bound the
  #                        FIDO2 PIN prompt -- crypttab(5): "this timeout
  #                        applies to waiting for the security device to show
  #                        up -- it does not apply to the PIN prompt for the
  #                        device (should one be needed)".
  #
  # Verified in the built initrd's /etc/crypttab:
  #   cryptroot /dev/disk/by-uuid/... - fido2-device=auto,token-timeout=2s
  boot.initrd.luks.devices."cryptroot".crypttabExtraOpts = [
    "fido2-device=auto"
    "token-timeout=2s"
  ];

  # Both hosts' FIDO2 credentials were enrolled with a plain
  # `systemd-cryptenroll --fido2-device=auto` (README.md), i.e. with
  # systemd-cryptenroll's default `--fido2-with-client-pin=yes`, so the LUKS2
  # JSON token carries `fido2-clientPin-required: true`. systemd-cryptsetup's
  # default unlock path for LUKS2 tokens is the libcryptsetup *token plugin*
  # (libcryptsetup-token-systemd-fido2.so), and that plugin answers -ENOANO
  # ("PIN needed") from its metadata alone, before it ever looks for a token
  # (systemd-262 src/cryptsetup/cryptsetup-tokens/luks2-fido2.c):
  #
  #     /* configured to use pin but none was provided */
  #     if ((required & FIDO2ENROLL_PIN) && strv_isempty(pins))
  #             return -ENOANO;
  #
  # systemd-cryptsetup then prompts "Please enter LUKS2 token PIN:" (and later
  # "Please enter security token PIN:") in a `for (;;)` loop that only ends on
  # anything other than -ENOANO -- and an empty answer normalises to a NULL pin
  # (crypt_normalize_pin(), pin_size == 0), so it re-prompts forever
  # (src/cryptsetup/cryptsetup.c, crypt_activate_by_token_pin_ask_password()).
  # The device probe only happens
  # after that, which is why the last boot's stage 1 in `journalctl -b 0` shows
  # 24 "Starting password query on /dev/tty1" lines between "Starting
  # Cryptography Setup for cryptroot" and the first "Set cipher aes ..." line
  # (i.e. all inside the pre-loop crypt_activate_by_token_pin() call, with the
  # YubiKey unplugged and `token-timeout=2s` never reached), plus one more in
  # the first pass of the main loop before "Security token not present ...".
  #
  # systemd's own (non-plugin) FIDO2 code does it the right way round: it calls
  # fido2_have_device() first and returns -EAGAIN when nothing is plugged in, so
  # the PIN prompt only appears once a token is actually present
  # (src/shared/cryptsetup-fido2.c: "Before we inquire for the PIN we'll need,
  # if we never talked to the device, check if the device actually is plugged
  # in. Otherwise we'll ask for the PIN already when the device is not plugged
  # in, which is confusing."). $SYSTEMD_CRYPTSETUP_USE_TOKEN_MODULE=0 switches
  # systemd-cryptsetup to exactly that code path (docs/ENVIRONMENT.md: "controls
  # whether to use the libcryptsetup 'token' plugin module logic even when
  # activating via FIDO2, PKCS#11, TPM2 ... Defaults to enabled"; the upstream
  # test suite flips it both ways in TEST-70). Nothing else changes: the same
  # LUKS2 token JSON is read by acquire_fido2_key_auto(), and a present token
  # still asks for its PIN and a touch. Unplugged, the sequence becomes
  # "Security token not present" -> token-timeout=2s -> passphrase prompt.
  #
  # Drop-in ("asDropin") because systemd-cryptsetup@cryptroot.service is
  # instantiated by systemd-cryptsetup-generator in stage 1, not defined here.
  # The alternative fix is to re-enroll without a client PIN
  # (`systemd-cryptenroll --fido2-with-client-pin=no`), which loses the
  # something-you-know factor in front of the token.
  boot.initrd.systemd.services."systemd-cryptsetup@cryptroot" = {
    overrideStrategy = "asDropin";
    environment.SYSTEMD_CRYPTSETUP_USE_TOKEN_MODULE = "0";
  };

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
