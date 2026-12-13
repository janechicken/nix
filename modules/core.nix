{
  config,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  isArm = pkgs.stdenv.hostPlatform.isAarch64;

  # Wine's ARM64 WoW64 needs two things nixpkgs does not give us:
  #
  # 1. ARM64X hybrid PE DLLs. nixpkgs configures wineWow64 with
  #    --enable-archs=aarch64,x86_64,i386, which yields pure ARM64 (0xaa64) DLLs
  #    in aarch64-windows/. Wine 11's dlls/ntdll/unix/loader.c refuses those for
  #    AMD64 (0x8664) processes and fails with STATUS_NOT_SUPPORTED (c00000bb),
  #    because only ARM64X hybrids (arm64ec + aarch64 in one image, with the
  #    .a64xrm section) can host both. Enabling arm64ec makes the aarch64 build
  #    emit those hybrids; llvm-mingw already ships arm64ec-w64-mingw32-clang.
  # 2. A CPU emulator for i386/AMD64 code. Wine's own dlls/xtajit64/ is a stub
  #    ("x64 emulation not implemented") that gets built as soon as arm64ec is
  #    enabled, so FEX's Hangover DLLs must be installed as xtajit.dll (i386,
  #    native ARM64) and xtajit64.dll (AMD64, ARM64EC) and must win over that
  #    stub. They are also exposed through WINEDLLPATH, from which Wine picks up
  #    <dllpath>/aarch64-windows/{xtajit,xtajit64}.dll for new prefixes (and for
  #    existing ones after `wine wineboot -u`).
  fexDlls = pkgs.callPackage ../pkgs/fex-wow64 { };

  # x86_64-linux keeps the pristine package so jane-pc keeps 100% cache hits.
  # The aarch64 build additionally has to keep every stripper away from the
  # ARM64X hybrids: any strip re-lays them out with e_lfanew 0x78 -> 0x80 without
  # updating the ARM64X DVRT offsets, which breaks the arm64ec/amd64 mapping at
  # runtime (see the comments in the override below).
  winePkg =
    if isArm then
      pkgs.wineWow64Packages.staging.overrideAttrs (
        old:
        let
          archsFlag = "--enable-archs=arm64ec,aarch64,i386";
          flags = old.configureFlags or [ ];
        in
        {
          configureFlags =
            if lib.any (f: lib.hasPrefix "--enable-archs=" f) flags then
              map (f: if lib.hasPrefix "--enable-archs=" f then archsFlag else f) flags
            else
              flags ++ [ archsFlag ];

          # An ARM64X hybrid is only loadable for AMD64 processes if its PE header
          # stays where lld put it. lld emits e_lfanew = 0x78 with an ARM64X DVRT
          # fixup for RVA 0x7c (FileHeader.Machine); a stripper that drops the
          # .debug_* sections rewrites the image with e_lfanew = 0x80 and leaves
          # the stale PE\0\0 at 0x78 without shifting the DVRT offsets. At runtime
          # update_arm64x_mapping() then patches the dead header instead of
          # Machine at 0x84, so nt->FileHeader.Machine stays 0xaa64 and virtual.c
          # rejects ntdll.dll for AMD64 with STATUS_NOT_SUPPORTED (c00000bb).
          #
          # Two strippers have to be disabled for that:
          # 1. nixpkgs' fixupPhase runs the *host* GNU `strip -S -p` over lib/,
          #    which understands PE and does exactly the above. This is the one
          #    that actually corrupts the build; stripExclude keeps it out of
          #    aarch64-windows/ (i386-windows/ has no DVRT and stays stripped).
          stripExclude = (old.stripExclude or [ ]) ++ [ "lib/wine/aarch64-windows/*" ];

          # 2. `make install` pipes the DLLs through
          #    `winebuild --builtin --strip-cmd=aarch64-w64-mingw32-strip`.
          #    llvm-strip is harmless on its own, but setting the arch strip
          #    commands to `true` keeps the PE images exactly as linked. makedep
          #    bakes the *expanded* strip command into the generated install rules
          #    at configure time, so both the variable definitions and those
          #    literal invocations have to be rewritten.
          postConfigure = (old.postConfigure or "") + ''
            sed -i -E 's/^(aarch64|arm64ec)_STRIP[[:space:]]*=.*/\1_STRIP = true/' Makefile
            sed -i -E 's/--strip-cmd=(aarch64|arm64ec)-w64-mingw32-strip/--strip-cmd=true/g' Makefile
          '';
        }
      )
    else
      pkgs.wineWow64Packages.staging;

  wine-wrapped = pkgs.symlinkJoin {
    name = "wine-wrapped";
    paths = lib.optionals isArm [ fexDlls ] ++ [ winePkg ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild =
      lib.optionalString isArm ''
        # Wine resolves dll_dir via realpath(dladdr(ntdll.so)) and searches
        # dll_dir BEFORE WINEDLLPATH. Copy wine/wineserver and ntdll.so as
        # regular files inside $out so realpath() lands in wine-wrapped instead
        # of winePkg, where Wine's built-in xtajit64.dll stub would shadow FEX.
        for f in bin/wine bin/wine64 bin/wineserver lib/wine/aarch64-unix/wine lib/wine/aarch64-unix/wine-preloader lib/wine/aarch64-unix/ntdll.so; do
          if [ -L "$out/$f" ]; then
            target=$(readlink -f "$out/$f")
            rm "$out/$f"
            install -m755 "$target" "$out/$f"
          fi
        done
      ''
      + ''
        for f in wine wine64 wineserver; do
          [ -x "$out/bin/$f" ] && wrapProgram "$out/bin/$f" \
            --prefix LD_LIBRARY_PATH : /run/opengl-driver/lib \
            ${lib.optionalString isArm "--prefix WINEDLLPATH : $out/lib/wine"}
        done
      ''
      + lib.optionalString isArm ''
        # symlinkJoin resolves name collisions by path order; pin these explicitly
        # so FEX's libwow64fex.dll/libarm64ecfex.dll always replace Wine's stub.
        ln -sf ${fexDlls}/lib/wine/aarch64-windows/xtajit.dll "$out/lib/wine/aarch64-windows/xtajit.dll"
        ln -sf ${fexDlls}/lib/wine/aarch64-windows/xtajit64.dll "$out/lib/wine/aarch64-windows/xtajit64.dll"
      '';
  };
in
{
  programs.nh = {
    enable = true;
    flake = "${config.users.users.jane.home}/nix";
    clean = {
      enable = true;
      extraArgs = "--keep-since 7d --keep 5";
    };
  };

  environment.systemPackages = (
    with pkgs;
    [
      lsd
      jq
      openssl
      wget
      fastfetch
      uutils-coreutils-noprefix
      procps
      (lib.meta.setPrio 11 toybox)
      bat
      btop
      home-manager
      zenity
      appimage-run
      p7zip-rar
      qrrs
      tmux
      pandoc
      python3Packages.weasyprint
      inputs.nixwrap.packages.${pkgs.stdenv.hostPlatform.system}.wrap
      wine-wrapped
      pkgs.winetricks
    ]
  );
  boot.loader.grub.configurationLimit = 8;

  nixpkgs.config = {
    allowUnfree = true;
  };
}
