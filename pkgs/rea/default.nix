{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  fetchNpmDeps,
  makeWrapper,
  nodejs_24,
  procps,
}:

buildNpmPackage (finalAttrs: {
  pname = "rea";
  version = "6.10.1-unstable-2026-11-26";

  src = fetchFromGitHub {
    owner = "morluto";
    repo = "rea";
    rev = "366e1d98c1b3ba31e7f9e33cd8779713f86b3099";
    hash = "sha256-85s/FdXeBNkrb2Vv9FxLqn5cUGHc0/o6Guw3Z/mX9mc=";
  };

  npmDeps = fetchNpmDeps {
    inherit (finalAttrs) src;
    hash = "sha256-RScbPWOP91q7qTQ/03qsJwJc0gAAPrac0mAAu2lHuRA=";
  };

  nodejs = nodejs_24;

  # IDA advertises read_binary_inventory_summary through the minimal
  # survey_binary reply, so binary_overview costs one RPC instead of paging
  # every procedure and string. Drop once upstream ships it.
  #
  # ida-idb-cache: reuse a SHA-256-keyed packed database so reopening a binary
  # skips IDA auto-analysis, and publish each finished analysis best-effort.
  # Drop once upstream ships a persistent database cache.
  patches = [
    ./ida-binary-inventory-summary.patch
    ./ida-idb-cache.patch
  ];

  nativeBuildInputs = [ makeWrapper ];

  # npmConfigHook runs `npm rebuild` after `npm ci --ignore-scripts`, which
  # re-runs install scripts; keep the build offline.
  npmRebuildFlags = [ "--ignore-scripts" ];

  # npm 11 runs packages named in `allowScripts` even under --ignore-scripts.
  # frida is optional and its postinstall downloads a toolchain: drop it.
  postPatch = ''
    ${nodejs_24}/bin/node -e 'const fs=require("fs");const d=JSON.parse(fs.readFileSync("package.json","utf8"));delete d.allowScripts;fs.writeFileSync("package.json",JSON.stringify(d,null,2)+"\n")'
  '';

  # `npm run compile` shells out to tsrs (a prebuilt Rust tsc) whose ELF
  # interpreter is /lib64/ld-linux-*, absent on NixOS, so execve fails ENOENT.
  # Run the pinned TypeScript compiler instead; same tsconfig, no --checkers.
  dontNpmBuild = true;
  buildPhase = ''
    runHook preBuild
    node scripts/clean-build-output.mjs
    node node_modules/typescript/bin/tsc -p tsconfig.build.json
    node scripts/record-catalog-digests.mjs
    node scripts/record-mcp-catalog.mjs
    node scripts/record-cli-commands.mjs
    node scripts/bundle-runtime.mjs
    node scripts/generate-skill-metadata.mjs
    node scripts/generate-cursor-plugin-skill.mjs
    runHook postBuild
  '';

  dontNpmInstall = true;
  installPhase = ''
    runHook preInstall

    npm prune --omit=dev --no-save --no-audit --no-fund --ignore-scripts

    mkdir -p $out/lib/rea $out/bin
    cp -r dist bridge skills scripts licenses third_party native package.json $out/lib/rea/
    cp README.md DISCLAIMER.md THIRD_PARTY_NOTICES.md LICENSE $out/lib/rea/
    cp -r node_modules $out/lib/rea/node_modules

    # procps: rea shells out to `ps` for process inspection.
    # NO_UPDATE_NOTIFIER: keep rea from spawning background update checks.
    makeWrapper ${nodejs_24}/bin/node $out/bin/rea \
      --add-flags $out/lib/rea/scripts/rea.mjs \
      --prefix PATH : ${lib.makeBinPath [ procps ]} \
      --set-default NO_UPDATE_NOTIFIER 1
    ln -s rea $out/bin/rea-agents

    runHook postInstall
  '';

  meta = {
    description = "Reverse engineer anything with agents, from app behavior down to native binaries";
    homepage = "https://github.com/morluto/rea";
    license = lib.licenses.mit;
    mainProgram = "rea";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
})
