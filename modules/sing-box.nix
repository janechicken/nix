# sing-box — on-demand VLESS (WS + TLS) TUN client for the home proxy.
#
# Manual only, by design: `sing-box-home.service` has no `wantedBy`, so boot never
# touches the tunnel and a broken subscription/endpoint can never take the network
# down with it. `vpn up|down|status|logs` drives the unit by hand.
#
# The VLESS UUID is deliberately *not* a sops secret and never enters the Nix
# store: it lives in an unmanaged file (`services.sing-box-home.uuidFile`) that
# ExecStartPre reads at start time. That step renders the Nix-store JSON template
# into /run/sing-box/config.json (0600) with the UUID substituted, then runs
# `sing-box check` so an invalid config fails before the TUN device exists.
#
# Routing model: everything goes through the tunnel except the VLESS endpoint
# itself (it must be reachable directly for the WS/TLS handshake), private/LAN
# ranges, and tailnet CGNAT space (100.64.0.0/10), so Tailscale keeps working.
#
# IPv4 only, end to end: the home endpoint (`jane-pi`, `web.blowiematron.xyz`)
# has no global IPv6, so an IPv6 dial black-holes until the client's timeout.
# `sb-tun0` therefore gets an IPv4 address only (which also means sing-box adds
# no IPv6 routes for it), DNS is `ipv4_only`, and the first route rule after the
# QUIC rejects is `ip_version = 6 -> reject`, so a literal IPv6 connection fails
# fast instead of hanging on the IPv4-only Pi.
#
# Tailscale on filtered Wi-Fi (`pasco.k12.fl.us` poisons
# controlplane.tailscale.com and blocks UDP/53) only works *through* the tunnel:
# `tailscaled`'s control plane, DERP and upstream DNS queries have to enter
# `sb-tun0` -> `vless-out` to escape the content filter, while peer traffic
# (100.79.36.7, MagicDNS 100.100.100.100) must stay on `tailscale0`. Tailscale
# installs `ip rule` entries at priority 5210 (`fwmark 0x80000 -> main`) and 5270
# (`lookup 52` for 100.64.0.0/10 -> tailscale0); sing-box's `iproute2_rule_index`
# defaults to 9000 and would therefore lose every lookup to them. Pinning it to
# 5100 puts sing-box's policy routing *first* (tun for tailscaled's own sockets)
# while `tun-in.route_exclude_address` keeps 100.64.0.0/10 out of `sb-tun0`'s
# routes, so tailnet destinations miss table 2022 and fall through to
# Tailscale's 5270 rule -> table 52 -> `tailscale0`. Same for the
# QUIC/HTTP3 reject below: the outer VLESS hop is TCP-only, so browsers must be
# pushed back to TCP/443 HTTP/2 instead of stalling on UDP/443.
#
# DNS is DoH (1.1.1.1, no bootstrap domain needed) over the tunnel; only the
# endpoint's own name resolves through direct DoH (1.0.0.1:443, IPv4-only,
# dialed straight out the physical interface). That bootstrap is deliberately
# not the system resolver: on IPv4-only networks UDP/53 is often blocked and
# /etc/resolv.conf may point at Tailscale MagicDNS, so `type = "local"` could
# never resolve the endpoint and the tunnel would fail to start.
#
# The bootstrap uses a *different* DoH address (1.0.0.1) than the tunnelled
# resolver (1.1.1.1) and is pinned to `direct` in `route.rules`, so it can never
# fall through to `route.final` (`vless-out`) and re-enter the tunnel it is
# bootstrapping. It is pinned by a route rule rather than `detour = "direct"`
# on the DNS server because a detour to this config's empty `direct` outbound
# makes sing-box refuse to start
# (`start dns-transport: detour to an empty direct outbound makes no sense`);
# `sing-box check` does not catch that, only `sing-box run` does.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.sing-box-home;

  singbox = "${pkgs.sing-box}/bin/sing-box";
  configDir = "/run/sing-box";
  configFile = "${configDir}/config.json";

  # JSON template with a "__UUID__" placeholder; `jq --arg` patches the real UUID
  # in at runtime so the secret never lands in /nix/store.
  template = pkgs.writeText "sing-box-home-template.json" (
    builtins.toJSON {
      log = {
        level = "info";
        timestamp = true;
      };

      dns = {
        servers = [
          {
            tag = "dns-remote";
            type = "https";
            server = "1.1.1.1";
            detour = "vless-out";
          }
          # Direct DoH by IP: no bootstrap domain, no UDP/53, no system
          # resolver, and a different address (1.0.0.1) than `dns-remote` so the
          # bootstrap can never collapse into the tunnelled server. No `detour`:
          # the transport dials out the auto-detected physical interface, and
          # `route.rules` pins 1.0.0.1:443 to `direct` so it cannot reach
          # `route.final`. (A `detour = "direct"` here would abort startup — see
          # the header comment.)
          {
            tag = "dns-direct";
            type = "https";
            server = "1.0.0.1";
            server_port = 443;
            path = "/dns-query";
          }
        ];
        rules = [
          # The endpoint name resolves through the direct DoH bootstrap, not the
          # tunnelled resolver (chicken-and-egg). No per-rule `strategy` here:
          # the legacy DNS rule option is deprecated in 1.14.0 (WARN on
          # `sing-box run`) and the config-wide settings below already make
          # every lookup A-only.
          {
            domain = [ "web.blowiematron.xyz" ];
            server = "dns-direct";
          }
        ];
        final = "dns-remote";
        # IPv4 only: the Pi has no global IPv6, so an AAAA answer would only
        # produce connections that black-hole. `ipv4_only` (not
        # `prefer_ipv4`) drops AAAA results entirely.
        strategy = "ipv4_only";
      };

      inbounds = [
        {
          type = "tun";
          tag = "tun-in";
          interface_name = "sb-tun0";
          # IPv4 only: an IPv6 address here would make sing-box create IPv6
          # routes on `sb-tun0`, and every IPv6 dial would then hang on the
          # IPv4-only Pi. The peer is unused anyway; the point is the /30.
          address = [ "172.19.0.1/30" ];
          # sing-box's Linux TUN default is 9000 bytes, which browsers happily
          # fill with data that then dies in the VLESS+WS/TLS encapsulation
          # (jumbo frames are dropped by the path MTU) and stalls the page.
          # 1400 leaves headroom for the outer headers.
          mtu = 1400;
          auto_route = true;
          strict_route = true;
          stack = "mixed";
          # Before Tailscale's 5210/5270 rules (see header): tailscaled's own
          # sockets are then policy-routed into the tunnel...
          iproute2_rule_index = 5100;
          # ...while tailnet destinations stay out of `sb-tun0`'s routes, so
          # they miss table 2022 and fall through to Tailscale's table 52. No
          # IPv6 entry is needed or wanted: `sb-tun0` has no IPv6 address, so
          # no IPv6 routes exist to exclude from.
          route_exclude_address = [ "100.64.0.0/10" ];
        }
      ];

      outbounds = [
        {
          type = "vless";
          tag = "vless-out";
          server = "web.blowiematron.xyz";
          server_port = 443;
          uuid = "__UUID__";
          tls = {
            enabled = true;
            server_name = "web.blowiematron.xyz";
          };
          transport = {
            type = "ws";
            path = "/_v/c8e3a194d5b27f06";
            headers.Host = "web.blowiematron.xyz";
            max_early_data = 2048;
            early_data_header_name = "Sec-WebSocket-Protocol";
          };
        }
        {
          type = "direct";
          tag = "direct";
        }
      ];

      route = {
        auto_detect_interface = true;
        # Same IPv4-only reasoning for any other domain-needing dial.
        default_domain_resolver = {
          server = "dns-direct";
          strategy = "ipv4_only";
        };
        rules = [
          # Sniff first so the DNS rule below can match by protocol.
          { action = "sniff"; }
          {
            protocol = "dns";
            action = "hijack-dns";
          }
          # QUIC/HTTP3 never survives the TCP-only VLESS+WS hop, and a dropped
          # UDP/443 just stalls the browser until its own timeout. Rejecting it
          # locally makes browsers fall back to TCP/443 HTTP/2 immediately.
          {
            protocol = "quic";
            action = "reject";
          }
          {
            network = "udp";
            port = 443;
            action = "reject";
          }
          # Defense in depth: with an IPv4-only `sb-tun0` and `ipv4_only` DNS,
          # IPv6 should never be dialed at all, but a literal IPv6 destination
          # (or a stale AAAA cache) would otherwise route out the physical
          # interface and black-hole on the IPv4-only Pi. Reject it locally so
          # it fails immediately and the client can fall back / give up.
          {
            ip_version = 6;
            action = "reject";
          }
          {
            ip_is_private = true;
            outbound = "direct";
          }
          # Tailscale CGNAT range — keep the tailnet off the tunnel.
          {
            ip_cidr = [ "100.64.0.0/10" ];
            outbound = "direct";
          }
          # The VLESS endpoint must be dialed directly to build the WS tunnel.
          {
            domain = [ "web.blowiematron.xyz" ];
            outbound = "direct";
          }
          # The direct DoH bootstrap is pinned to `direct` explicitly, so it can
          # never fall through to `route.final` (`vless-out`) and loop back into
          # the tunnel it bootstraps.
          {
            ip_cidr = [ "1.0.0.1/32" ];
            outbound = "direct";
          }
        ];
        final = "vless-out";
      };
    }
  );

  # ExecStartPre: file -> validated /run config. Runs as root (no User=), so the
  # unit's capabilities and the TUN device setup are unconstrained.
  renderConfig = pkgs.writeShellScript "sing-box-home-render-config" ''
    set -euo pipefail

    uuid_file=${lib.escapeShellArg cfg.uuidFile}

    if ! [ -r "$uuid_file" ]; then
      echo "sing-box-home: cannot read UUID file: $uuid_file" >&2
      echo "sing-box-home: create it containing your VLESS UUID (chmod 600)" >&2
      exit 1
    fi

    uuid=$(${pkgs.coreutils}/bin/tr -d '[:space:]' < "$uuid_file")
    if [ -z "$uuid" ]; then
      echo "sing-box-home: UUID file is empty: $uuid_file" >&2
      exit 1
    fi

    umask 077
    ${pkgs.jq}/bin/jq --arg uuid "$uuid" \
      '(.outbounds[] | select(.tag == "vless-out") | .uuid) = $uuid' \
      ${template} > ${configFile}
    ${pkgs.coreutils}/bin/chmod 0600 ${configFile}

    # Fail fast: a bad config must never reach `sing-box run`.
    ${singbox} check -c ${configFile}
  '';

  vpn = pkgs.writeShellApplication {
    name = "vpn";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      usage() {
        cat >&2 <<'EOF'
      usage: vpn <command>

        up      start the sing-box home tunnel (sudo)
        down    stop the sing-box home tunnel (sudo)
        status  show unit status
        logs    last 50 journal lines
      EOF
      }

      case ''${1:-} in
        up)
          sudo systemctl start sing-box-home.service
          printf 'sing-box-home: %s\n' "$(systemctl is-active sing-box-home.service || true)"
          ;;
        down)
          sudo systemctl stop sing-box-home.service
          printf 'sing-box-home: %s\n' "$(systemctl is-active sing-box-home.service || true)"
          ;;
        status)
          # systemctl status exits 3 for an inactive unit; that is the honest code.
          exec systemctl status sing-box-home.service --no-pager
          ;;
        logs)
          exec journalctl -u sing-box-home.service -n 50 --no-pager
          ;;
        *)
          usage
          exit 1
          ;;
      esac
    '';
  };
in
{
  options.services.sing-box-home = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Install the sing-box client and the `vpn` wrapper, and define
        `sing-box-home.service`. The service is never started at boot; it is
        started on demand with `vpn up`.
      '';
    };

    uuidFile = lib.mkOption {
      type = lib.types.str;
      default = "${config.users.users.jane.home}/.config/sing-box/uuid";
      description = ''
        File holding the VLESS UUID, read at service start. Kept outside the Nix
        store and out of sops on purpose; the file is never committed.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      pkgs.sing-box
      vpn
    ];

    systemd.services.sing-box-home = {
      description = "sing-box home VLESS TUN client";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      # Intentionally no `wantedBy`: on-demand only, never at boot.
      serviceConfig = {
        Type = "simple";
        RuntimeDirectory = "sing-box";
        RuntimeDirectoryMode = "0700";
        # CAP_DAC_READ_SEARCH: the UUID file is jane:users 0600, so root needs
        # it to read the file once CapabilityBoundingSet drops DAC overrides.
        CapabilityBoundingSet = [
          "CAP_DAC_READ_SEARCH"
          "CAP_NET_ADMIN"
          "CAP_NET_BIND_SERVICE"
          "CAP_NET_RAW"
        ];
        Restart = "on-failure";
        RestartSec = "5s";
        LimitNPROC = 512;
        LimitNOFILE = 1048576;
        ExecStartPre = renderConfig;
        ExecStart = "${singbox} run -c ${configFile}";
      };
    };
  };
}
