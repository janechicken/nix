# ida-pro — wrapper around an out-of-band IDA Pro installation.
#
# IDA is proprietary; the install lives under ~/.local/opt/ida
# (user-managed, not built by nix). NixOS has no /usr/lib, so the raw
# binaries fail with `libXext.so.6: cannot open shared object file`. This
# derivation only assembles the *library* dependencies IDA ships without
# (X11, xcb, GL, stdc++, …) and wraps `ida` / `idat` with an LD_LIBRARY_PATH
# pointing at them plus the install dir itself (IDA loads libida.so and its
# bundled Qt from its own directory — keep it LAST so its own libs win).
#
# The lib set was derived by running `ldd` over ida/idat/libida*/idapython3
# and the Qt platform plugins (plugins/platforms, xcbglintegrations,
# wayland-*) and resolving every `not found`. The xcb-util split libs are
# needed by the Qt xcb platform plugin; libdrm by the EGL integration;
# libSM/libICE/pcre2/libgssapi_krb5 by Qt 6.8's xcb QPA plugin.
#
# `idaInstallDir` is expanded at RUNTIME (the wrapper scripts contain the
# literal `$HOME/...`, never `~`, which does not expand inside double
# quotes), so the same store path works for any user.
{
  lib,
  stdenvNoCC,
  makeDesktopItem,
  copyDesktopItems,
  gcc,
  libglvnd,
  libx11,
  libxext,
  libxtst,
  libxkbcommon,
  glib,
  zlib,
  freetype,
  fontconfig,
  dbus,
  wayland,
  libxcb,
  xcbutilcursor,
  xcbutilimage,
  xcbutilkeysyms,
  xcbutilwm,
  xcbutilrenderutil,
  xcbutil,
  libdrm,
  libsecret,
  libsm,
  libice,
  pcre2,
  krb5,
  ida-pro-mcp,
  idaInstallDir ? "$HOME/.local/opt/ida",
}:

let
  # Library-bearing outputs only. Most of these packages split dev/lib
  # outputs; referencing .out/.lib directly keeps the closure slim.
  libPaths = [
    gcc.cc.lib
    libglvnd.out
    libx11.out
    libxext.out
    libxtst.out
    libxkbcommon.out
    glib.out
    zlib.out
    freetype.out
    fontconfig.lib
    dbus.lib
    wayland.out
    libxcb.out
    xcbutilcursor.out
    xcbutilimage.out
    xcbutilkeysyms.out
    xcbutilwm.out
    xcbutilrenderutil.out
    xcbutil.out
    libdrm.out
    libsecret.out # dlopened by IDA for secret storage
    libsm.out
    libice.out
    pcre2.out # libpcre2-16.so.0, Qt's xcb plugin
    krb5.lib # libgssapi_krb5.so.2, pulled in by libSM's audit path
  ];

  libDirs = lib.concatStringsSep ":" (map (p: "${p}/lib") libPaths);

  # Single source of truth for the install dir: a shell variable holding the
  # runtime-expanded path. Every wrapper derives both LD_LIBRARY_PATH and the
  # exec target from it, so overriding idaInstallDir cannot desynchronise them.
  installDir = ''IDA_DIR="${idaInstallDir}"'';

  # Install dir LAST: IDA's own bundled Qt/libida must win over nixpkgs' Qt.
  ldLibraryPath = ''export LD_LIBRARY_PATH="${libDirs}:$IDA_DIR''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"'';

  desktopItem = makeDesktopItem {
    name = "ida-pro";
    desktopName = "IDA Pro";
    genericName = "Disassembler";
    comment = "Interactive Disassembler (IDA Pro 9.5)";
    exec = "ida %f";
    icon = "ida-pro";
    categories = [ "Development" ];
    terminal = false;
  };
in
stdenvNoCC.mkDerivation {
  pname = "ida-pro";
  version = "9.5";

  dontUnpack = true;
  dontBuild = true;

  nativeBuildInputs = [ copyDesktopItems ];
  desktopItems = [ desktopItem ];

  installPhase =
    let
      guiWrapper = name: ''
        #!${stdenvNoCC.shell}
        # IDA resolves libida.so and its bundled Qt from its own dir; that
        # entry must stay last in LD_LIBRARY_PATH. Without the libdirs NixOS
        # has no /usr/lib to fall back on and the binary dies on libXext.so.6.
        ${installDir}
        ${ldLibraryPath}
        if [ ! -e "$IDA_DIR/${name}" ]; then
          echo "ida-pro: $IDA_DIR/${name} not found." >&2
          echo "ida-pro: install IDA Pro 9.5 into \"$IDA_DIR\", or override idaInstallDir." >&2
          exit 1
        fi
        # Deliberately no IDADIR here: upstream warns that exporting it
        # globally interferes with the GUI's own install-dir detection. Only
        # the idalib entry points below get it.
        exec "$IDA_DIR/${name}" "$@"
      '';

      # idalib-mcp dlopens libidalib.so out of IDADIR and ida-pro-mcp talks to
      # a running IDA; both need the same library env plus IDADIR.
      mcpWrapper = name: ''
        #!${stdenvNoCC.shell}
        ${installDir}
        ${ldLibraryPath}
        export IDADIR="$IDA_DIR"
        exec "${ida-pro-mcp}/bin/${name}" "$@"
      '';

      writeWrappers =
        names: body:
        lib.concatMapStringsSep "\n" (name: ''
          cat > $out/bin/${name} <<'EOF'
          ${body name}
          EOF
          chmod +x $out/bin/${name}
        '') names;
    in
    ''
      runHook preInstall
      mkdir -p $out/bin
      ${writeWrappers [ "ida" "idat" ] guiWrapper}
      ${writeWrappers [ "ida-pro-mcp" "idalib-mcp" ] mcpWrapper}
      runHook postInstall
    '';

  meta = {
    description = "Wrapper for an out-of-band IDA Pro 9.5 install (fixes NixOS shared-library resolution)";
    homepage = "https://hex-rays.com/ida-pro/";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = "ida";
  };
}
