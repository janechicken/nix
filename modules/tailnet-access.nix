# Remote access and file transfer over the Tailscale mesh only.
#
# SSH is the one transport here: an interactive shell plus SFTP/`scp`/`rsync`/
# `sshfs`, all served by the same `sshd`. Enforcement is at the socket level,
# not in a firewall hook: systemd's cgroup BPF allow-list (`IPAddressAllow` +
# `IPAddressDeny = [ "any" ]`) is installed on the `sshd` unit, so packets from
# anything that is not a Tailscale peer or loopback are dropped before the
# handshake completes and `sshd` never forks a session — no auth prompt, no
# banner, and from outside the tailnet port 22 simply looks filtered. That keeps
# the policy true even though both hosts currently run
# `networking.firewall.enable = false`; the firewall lines at the bottom are the
# same policy for the day the firewall is switched back on.
#
# Auth is key-only. The two keys below are public halves of the sops-nix
# identities in secrets/sops-nix.nix (`~/.ssh/id_ed25519`, and the YubiKey
# resident `sk-ssh-ed25519@openssh.com` key); NixOS writes them to
# ~/.ssh/authorized_keys, replacing whatever was there by hand.
#
# Nothing here is exposed to the LAN or the internet: no global port 22, and
# `services.openssh.openFirewall` stays off. For drops that should not need a
# login at all, Taildrop (`tailscale file cp <file> <host>:`) is tailnet-only by
# construction and needs no config beyond a running tailscaled.
#
# Syncthing (modules/syncthing.nix) is deliberately left alone: it syncs over
# the tailnet when it can and falls back to DERP, and its own device-ID + TLS
# handshake is what authorises a peer.
{
  config,
  pkgs,
  ...
}:
let
  jane = config.users.users.jane;

  # Every Tailscale node gets an address out of these ranges, carried on
  # tailscale0.
  tailnetCIDRs = [
    "100.64.0.0/10" # IPv4 CGNAT range Tailscale hands out
    "fd7a:115c:a1e0::/48" # Tailscale's IPv6 ULA range
  ];
in
{
  services.openssh = {
    enable = true;

    # Never a global open port; the firewall rules below are interface-scoped.
    openFirewall = false;

    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [ jane.name ];
      UseDns = false;
      # `Subsystem sftp` is the NixOS default (`allowSFTP`); it is what makes
      # `sftp`, `scp` (OpenSSH >= 9) and `rsync`/`sshfs` work over this daemon.
    };
  };

  # Tailnet + loopback only. The allow list only narrows what the deny list
  # removes, so both are needed; with `IPAddressDeny = [ "any" ]` this is a
  # strict allow-list.
  systemd.services.sshd.serviceConfig = {
    IPAddressAllow = [
      "127.0.0.1/32"
      "::1/128"
    ]
    ++ tailnetCIDRs;
    IPAddressDeny = [ "any" ];
  };

  # Same policy if the firewall is ever re-enabled: port 22 lives on
  # tailscale0 (already a trusted interface in modules/tailscale.nix) and
  # nowhere else.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 22 ];

  # Client side of the same story: transfer tooling on both hosts.
  environment.systemPackages = with pkgs; [
    openssh
    rsync
    sshfs
  ];

  # Public keys only — the private halves stay in sops-nix at runtime.
  users.users.jane.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPkGH0LSBLStK0wPNftVxJiQklR/Qum/cjzjJitk+1sE jane@nix"
    "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAII7Z44P9200OB4HnskmL2yxVRJk+gM1hgjHtkKobDjETAAAABHNzaDo= jane@jane-pc"
  ];
}
