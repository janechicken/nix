{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  # `DT_NEEDED` entries of the bundled `cua-driver` binary. `autoPatchelfHook`
  # fails the build on anything it cannot resolve, so a missing entry is loud.
  # `libxkbcommon` is also probed at run time for text synthesis.
  libx11,
  libxi,
  libxkbcommon,
}:

let
  sources = lib.importJSON ./sources.json;

  system = stdenv.hostPlatform.system;

  srcs =
    sources.sources.${system}
      or (throw "pkgs/cua-driver: no prebuilt upstream release for ${system}; run pkgs/cua-driver/update.sh");

  platform = fetchurl srcs;
  skills = fetchurl sources.skills;
in
stdenv.mkDerivation (finalAttrs: {
  pname = "cua-driver";
  inherit (sources) version;

  __structuredAttrs = true;
  strictDeps = true;

  # Two tarballs, both with a single versioned top-level directory that is
  # stripped here so the install phase can address `./platform` and `./skills`.
  unpackPhase = ''
    runHook preUnpack

    mkdir -p platform skills
    tar --extract --gzip --file ${platform} --directory ./platform --strip-components=1
    tar --extract --gzip --file ${skills} --directory ./skills --strip-components=1

    runHook postUnpack
  '';

  dontBuild = true;

  nativeBuildInputs = [ autoPatchelfHook ];

  buildInputs = [
    libx11
    libxi
    libxkbcommon
    stdenv.cc.cc.lib
  ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin" "$out/share/cua-driver/skills" "$out/share/doc/cua-driver"

    install -m 0755 ./platform/cua-driver ./platform/cua-cursor-theme "$out/bin/"

    # Agent skill pack (`SKILL.md`, `LINUX.md`, `WORKFLOW.md`, ...). Installed
    # as a directory so modules/cua-driver.nix can symlink it whole into the
    # skill directory agents read.
    cp --archive ./skills/. "$out/share/cua-driver/skills/"

    install -m 0644 ./platform/LICENSE ./platform/THIRD_PARTY_NOTICES.md \
      "$out/share/doc/cua-driver/"

    runHook postInstall
  '';

  passthru.updateScript = ./update.sh;

  meta = {
    description = "Computer-use driver that lets agents observe and operate native GUI apps";
    homepage = "https://cua.ai/cua-driver";
    downloadPage = "https://github.com/trycua/cua/releases?q=cua-driver-rs";
    changelog = "https://github.com/trycua/cua/releases/tag/cua-driver-rs-v${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "cua-driver";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
