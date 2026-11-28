{ pkgs, ... }:

{
  programs.nix-ld = {
    enable = true;
    libraries = with pkgs; [
      glib
      gtk3
      libGL
      python3
      python3Packages.pygobject3
      gobject-introspection
      libx11
      # IDA Pro 9.5 (and its bundled Qt 6 xcb QPA plugin) additionally needs
      # these; without them `~/.local/opt/ida/ida` dies on libSM.so.6,
      # libICE.so.6, libXtst.so.6, libxkbcommon.so.0, libpcre2-16.so.0 and
      # libgssapi_krb5.so.2. `nix-ld` applies `lib.getLib`, so the bare names
      # resolve to the `lib` outputs (dbus -> dbus.lib, krb5 -> krb5.lib, …).
      libsm
      libice
      libxtst
      libxkbcommon
      libxext
      dbus
      freetype
      fontconfig
      pcre2
      krb5
    ];
  };
}
