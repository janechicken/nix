final: prev: {
  # Local packaging in pkgs/cua-driver/ (upstream's prebuilt release, pinned in
  # pkgs/cua-driver/sources.json and bumped with pkgs/cua-driver/update.sh).
  # `callPackage` with no arguments so the pinned nixpkgs supplies the inputs.
  cua-driver = final.callPackage ../pkgs/cua-driver/package.nix { };
}
