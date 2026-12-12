# Discord 1.0.171's hosted bootstrap reads `resources/build_info.json` and, when
# `disableUpdater` is set, registers `localModulesRoot` as the node
# `globalPaths` root for the native modules (`require("discord_desktop_core")`).
# nixpkgs moved the module layout to `modules/<name>/`, but the matching
# build_info patch only landed upstream one day after the pinned nixpkgs
# (6199c76f8 "discord: Fix updater patch to align with the new updater"), so
# without it the updater never commits any module path, `globalPaths` stays
# empty and startup dies with:
#   Error: Cannot find module 'discord_desktop_core'
# Mirrors that patch; drop this overlay once the nixpkgs input is bumped past it.
final: prev:
let
  # Same feature flags the module requests, so the patched derivation is the one
  # the wrapper is built around (`override` below keeps `unwrappedDiscord`).
  patchedUnwrapped =
    (prev.discord.override { withVencord = true; }).passthru.unwrappedDiscord.overrideAttrs
      (old: {
        nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.jq ];

        postInstall = (old.postInstall or "") + ''
          for app in $out/opt/*/; do
            jq --arg root "''${app}modules" \
              '. + { disableUpdater: true, localModulesRoot: $root }' \
              "$app/resources/build_info.json" > build_info.json
            install -m444 build_info.json "$app/resources/build_info.json"
          done
        '';
      });
in
{
  discord = prev.discord.override {
    withVencord = true;
    unwrappedDiscord = patchedUnwrapped;
  };
}
