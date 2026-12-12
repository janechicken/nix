{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeBinaryWrapper,
  wrapGAppsHook3,
  # Electron / Chromium runtime libraries. Keep this list in sync with the
  # `DT_NEEDED` entries of the bundled `t3code` binary; `autoPatchelfHook` fails
  # the build on anything it cannot resolve, so a missing entry is loud.
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  cairo,
  cups,
  dbus,
  expat,
  glib,
  gtk3,
  libGL,
  libdrm,
  libgbm,
  libnotify,
  libpulseaudio,
  libsecret,
  libx11,
  libxcb,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxrandr,
  libxscrnsaver,
  libxshmfence,
  libxtst,
  nspr,
  nss,
  pango,
  pciutils,
  systemd,
  vulkan-loader,
  enableAzureDevOps ? false,
  azure-cli,
  azure-cli-extensions,
  enableBitbucket ? false,
  bitbucket-cli,
  enableClaude ? false,
  claude-code,
  # T3 Connect (relay + Clerk sign-in). Upstream's release builds already bake
  # in the public relay/Clerk identifiers, so this only decides whether
  # `cloudflared` is in the runtime closure and whether
  # `T3CODE_CLOUDFLARED_PATH` points at it.
  enableConnect ? true,
  cloudflared,
  enableCodex ? true,
  codex,
  enableCursor ? false,
  code-cursor,
  enableCursorCli ? false,
  cursor-cli,
  enableGitHub ? true,
  gh,
  enableGit ? true,
  git,
  enableGitLab ? false,
  glab,
  enableJujutsu ? false,
  jujutsu,
  enableOpencode ? false,
  opencode,
  # Node.js runtime for the features that shell out to a real `node` binary.
  # Upstream's release builds are compiled executables (not `node`), so
  # `resolveNodeExecutable` (`packages/shared/src/nodeRuntime.ts`) walks PATH for
  # a `node` that is not itself and throws
  # `NodeRuntimeUnavailableError` -> "<feature> requires Node.js" when it finds
  # none. That covers the Antigravity provider (install/verify + the sign-in
  # browser helper) and local device support / device automation. Upstream wants
  # >= 22.19.0; nixpkgs' `nodejs` (24.x) satisfies it.
  enableNodeRuntime ? true,
  nodejs,
  # The resource monitor sidecar ships prebuilt inside the CLI tarball
  # (`resource-monitor/linux-<node arch>/t3-resource-monitor`).
  enableResourceMonitor ? true,
  # Agent CLIs T3 Code shells out to that nixpkgs has no flag for yet
  # (e.g. `pi`, whose provider driver resolves the bare `pi` command on PATH).
  extraRuntimePackages ? [ ],
}:

let
  sources = lib.importJSON ./sources.json;

  system = stdenv.hostPlatform.system;

  srcs =
    sources.sources.${system}
      or (throw "pkgs/t3code: no prebuilt upstream release for ${system}; run pkgs/t3code/update.sh");

  # Upstream names the tarball's per-arch resource-monitor directory after the
  # Node platform string (`linux-x64`, `linux-arm64`), not the Nix system.
  nodeArch = stdenv.hostPlatform.node.arch;

  deb = fetchurl srcs.deb;
  cli = fetchurl srcs.cli;

  runtimePackages =
    lib.optionals enableAzureDevOps [
      (azure-cli.withExtensions [ azure-cli-extensions.azure-devops ])
    ]
    ++ lib.optionals enableBitbucket [ bitbucket-cli ]
    ++ lib.optionals enableClaude [ claude-code ]
    ++ lib.optionals enableCodex [ codex ]
    ++ lib.optionals enableCursor [ code-cursor ]
    ++ lib.optionals enableCursorCli [ cursor-cli ]
    ++ lib.optionals enableGitHub [ gh ]
    ++ lib.optionals enableGit [ git ]
    ++ lib.optionals enableGitLab [ glab ]
    ++ lib.optionals enableJujutsu [ jujutsu ]
    ++ lib.optionals enableOpencode [ opencode ]
    ++ lib.optionals enableNodeRuntime [ nodejs ]
    ++ extraRuntimePackages;

  wrapperArgs =
    lib.optionals (runtimePackages != [ ]) [
      "--prefix"
      "PATH"
      ":"
      (lib.makeBinPath runtimePackages)
    ]
    ++ lib.optionals enableResourceMonitor [
      "--set-default"
      "T3CODE_RESOURCE_MONITOR_PATH"
      "${placeholder "out"}/libexec/t3/resource-monitor/linux-${nodeArch}/t3-resource-monitor"
    ]
    # The relay tunnel shells out to cloudflared; upstream probes it for a
    # minimum version (2026.10.3), which nixpkgs' current release satisfies.
    ++ lib.optionals enableConnect [
      "--set-default"
      "T3CODE_CLOUDFLARED_PATH"
      (lib.getExe cloudflared)
    ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "t3code";
  inherit (sources) version;

  __structuredAttrs = true;
  strictDeps = true;

  dontUnpack = true;

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    makeBinaryWrapper
    wrapGAppsHook3
  ];

  buildInputs = [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    cairo
    cups
    dbus
    expat
    glib
    gtk3
    libGL
    libdrm
    libgbm
    libsecret
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    libxscrnsaver
    libxshmfence
    libxtst
    nspr
    nss
    pango
    stdenv.cc.cc.lib
    systemd
    vulkan-loader
  ];

  # The vendored tree is not ours to fix up: it carries foreign-architecture
  # prebuilds (`resources/node_modules/node-pty/prebuilds/linux-x64/pty.node`
  # inside the aarch64 deb) and a musl-linked `koffi.node`, both of which the
  # host `strip` cannot process. Upstream already ships stripped binaries.
  dontStrip = true;

  # `koffi` bundles a musl build of its N-API addon for the same arch
  # (`@koromix/koffi-linux-*/musl_*/koffi.node`). It is never loaded on glibc,
  # and no musl libc is in the closure by design.
  autoPatchelfIgnoreMissingDeps = [ "libc.musl-*" ];

  # Chromium dlopens these at run time (GL/EGL, DRM, PulseAudio, libpci), and
  # Electron's Linux notification backend dlopens `libnotify.so.4`
  # (`libnotify_notification.cc`), so `autoPatchelfHook` cannot discover them
  # from `DT_NEEDED`. Prepend their directories the way nixpkgs' own `electron`
  # packaging does.
  runtimeDependencies = [
    libGL
    libdrm
    libnotify
    libpulseaudio
    libsecret
    libxshmfence
    pciutils
  ];

  # `t3` links against the bundled `lib/libatomic.so.1` (`$ORIGIN/lib` in the
  # tarball, which `autoPatchelfHook` rewrites). Pin the directory explicitly so
  # the library stays discoverable regardless of how the rpath is rebuilt.
  appendRunpaths = [ "${placeholder "out"}/libexec/t3/lib" ];

  # `wrapGAppsHook3` is here for its `gappsWrapperArgs` (GSettings schemas,
  # XDG_DATA_DIRS, GIO modules) only; the wrapping happens in `postFixup`.
  dontWrapGApps = true;

  installPhase = ''
    runHook preInstall

    mkdir -p deb cli "$out/bin" "$out/libexec" "$out/share"

    dpkg-deb --extract ${deb} ./deb
    tar --extract --gzip --file ${cli} --directory ./cli --strip-components=1

    # CLI tree: `t3` resolves `client/` (the web UI) and `node_modules/`
    # relative to its own path.
    mkdir -p "$out/libexec/t3"
    cp --archive ./cli/. "$out/libexec/t3/"

    # Desktop app: Electron derives `process.resourcesPath` from the location of
    # the executable, so `resources/` must stay a sibling of `t3code`.
    mkdir -p "$out/libexec/t3code-desktop"
    cp --archive "./deb/opt/T3 Code (Beta)/." "$out/libexec/t3code-desktop/"

    cp --archive ./deb/usr/share/. "$out/share/"

    chmod -R u+w "$out"

    # The SUID bit cannot exist in the Nix store; Chromium falls back to its
    # unprivileged user-namespace sandbox, exactly like nixpkgs' own Electron.
    chmod 0755 "$out/libexec/t3code-desktop/chrome-sandbox"

    # Prefer nixpkgs' Vulkan loader over Electron's bundled copy so that the
    # system ICDs (`/run/opengl-driver/share/vulkan/icd.d`) are visible.
    rm "$out/libexec/t3code-desktop/libvulkan.so.1"
    ln -s "${lib.getLib vulkan-loader}/lib/libvulkan.so.1" \
      "$out/libexec/t3code-desktop/libvulkan.so.1"

    # Upstream's desktop entry hardcodes the Debian install prefix.
    substituteInPlace "$out/share/applications/t3code.desktop" \
      --replace-fail 'Exec="/opt/T3 Code (Beta)/t3code" %U' 'Exec=t3code-desktop %U'

    runHook postInstall
  '';

  postFixup = ''
    # Wayland/Ozone is intentionally *not* forced here: the previous packaging
    # ran nixpkgs' `electron` with no ozone flags, i.e. under XWayland, and
    # `--ozone-platform-hint=auto` would silently change the windowing backend.
    makeBinaryWrapper "$out/libexec/t3/t3" "$out/bin/t3" \
      ${lib.escapeShellArgs wrapperArgs}

    makeBinaryWrapper "$out/libexec/t3code-desktop/t3code" "$out/bin/t3code-desktop" \
      ${lib.escapeShellArgs wrapperArgs} \
      "''${gappsWrapperArgs[@]}" \
      --inherit-argv0
  '';

  passthru.updateScript = ./update.sh;

  meta = {
    description = "Minimal web GUI for coding agents";
    homepage = "https://t3.codes";
    downloadPage = "https://t3.codes/download";
    changelog = "https://github.com/pingdotgg/t3code/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [
      _0x4bs3nt
      iamanaws
      qweered
    ];
    mainProgram = "t3code-desktop";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
