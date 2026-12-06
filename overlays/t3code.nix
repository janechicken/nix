final: prev: {
  # Local packaging in pkgs/t3code/ (upstream's prebuilt release, pinned in
  # pkgs/t3code/sources.json and bumped with pkgs/t3code/update.sh). Only
  # `t3code` is replaced; nixpkgs stays pinned so linux-mahua / mesa-mahua keep
  # their cache.nixos.org hits.
  t3code = final.callPackage ../pkgs/t3code/package.nix { };
}
