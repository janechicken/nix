# T3 Code packaged by a dedicated `nixpkgs-t3code` flake input rather than the
# main `nixpkgs` pin: `nix flake update nixpkgs-t3code` (or a plain
# `nix flake update`) follows upstream's packaging on its own schedule, while
# `nixpkgs` stays where it is so linux-mahua / mesa-mahua keep their
# cache.nixos.org store paths. Only `t3code` is replaced; nothing else from the
# second nixpkgs instance leaks into the package set.
#
# Upstream's packaging covers its own wrapper flags, but this config needs two
# more things, so they are layered on top here instead of forking the
# derivation under `pkgs/`:
#   * `enableConnect`: bakes upstream's public T3 Connect relay/Clerk
#     identifiers into the web/server/desktop bundles at build time (nixpkgs
#     exports them nowhere, and they can only be set while bundling).
#   * `extraRuntimePackages`: extra PATH entries for the wrapper, for agent CLIs
#     T3 Code has no nixpkgs flag for (e.g. `pi`, which the pi provider spawns
#     as the bare `pi` command).
{ inputs }:
final: prev:
let
  t3codePkgs = import inputs.nixpkgs-t3code {
    system = prev.stdenv.hostPlatform.system;
    config = prev.config;
  };

  mkT3Code = final.lib.makeOverridable (
    {
      enableConnect ? false,
      extraRuntimePackages ? [ ],
      ...
    }@args:
    let
      passthroughArgs = builtins.removeAttrs args [
        "enableConnect"
        "extraRuntimePackages"
      ];

      unwrapped =
        if enableConnect then
          t3codePkgs.t3code.unwrapped.overrideAttrs (old: {
            # Same public, non-secret values upstream bakes into its official
            # builds (verbatim from `.env.example`). `loadRepoEnv` in
            # scripts/lib/public-config.ts reads them from the process
            # environment and derives the `VITE_*` aliases consumed by
            # apps/{web,server,desktop}/vite.config.ts.
            preBuild = (old.preBuild or "") + ''
              export T3CODE_CLERK_PUBLISHABLE_KEY=pk_live_Y2xlcmsudDMuY29kZXMk
              export T3CODE_CLERK_JWT_TEMPLATE=t3-relay
              export T3CODE_CLERK_CLI_OAUTH_CLIENT_ID=hzxSgY2cH10sDU2r
              export T3CODE_RELAY_URL=https://relay.t3.codes
            '';
          })
        else
          t3codePkgs.t3code.unwrapped;

      # Keep the resource monitor in step with the (possibly overridden)
      # unwrapped build, but stay compatible with packagings that do not
      # ship the sidecar.
      base = t3codePkgs.t3code.override (
        passthroughArgs
        // {
          t3code-unwrapped = unwrapped;
        }
        // final.lib.optionalAttrs (t3codePkgs.t3code ? resourceMonitor) {
          t3code-resource-monitor = t3codePkgs.t3code.resourceMonitor;
        }
      );
    in
    if extraRuntimePackages == [ ] then
      base
    else
      # Re-wrap instead of overriding: the argv0/env wrappers already on the
      # binaries are preserved because `wrapProgram` renames the existing
      # entry to `*-wrapped` and execs it from the new wrapper.
      final.symlinkJoin {
        inherit (base) pname version;
        paths = [ base ];
        nativeBuildInputs = [ final.makeBinaryWrapper ];
        postBuild = ''
          for program in "$out/bin"/*; do
            wrapProgram "$program" --prefix PATH : ${final.lib.makeBinPath extraRuntimePackages}
          done
        '';
        meta = base.meta;
        passthru = base.passthru // {
          inherit unwrapped;
        };
      }
  );
in
{
  t3code = mkT3Code { };
}
