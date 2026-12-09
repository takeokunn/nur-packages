{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchPnpmDeps,
  pnpmConfigHook,
  pnpm_10,
  nodejs_24,
  python3,
  makeWrapper,
  cctools,
  xcbuild,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "open-design";
  version = "0.27.4";

  src = fetchFromGitHub {
    owner = "nexu-io";
    repo = "open-design";
    tag = "open-design-v${finalAttrs.version}";
    hash = "sha256-uaj2Uejs7+ResvYAu9f6Tn+DNZiWTkUuNzMGXj36Uu0=";
  };

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_10;
    hash = "sha256-w+TZGHG6i/gR5xtxkxbQymDDkThZ9cCZcpECBrgnM8I=";
    fetcherVersion = 3;
  };

  nativeBuildInputs = [
    nodejs_24
    pnpm_10
    pnpmConfigHook
    python3
    makeWrapper
  ]
  # node-gyp archives with libtool and probes the SDK with xcrun on Darwin.
  ++ lib.optionals stdenv.hostPlatform.isDarwin [
    cctools
    xcbuild
  ];

  env = {
    CI = "true";
    NEXT_TELEMETRY_DISABLED = "1";
    # node-gyp compiles against the headers of the nodejs above instead of downloading them.
    npm_config_nodedir = nodejs_24;
  };

  buildPhase = ''
    runHook preBuild

    node scripts/postinstall.mjs build
    NODE_ENV=production pnpm --filter @open-design/web exec next build

    # The daemon's runtime dependencies alone. Injecting workspace packages lets deploy install from
    # the lockfile; --legacy would resolve versions again, which needs the registry.
    pnpm --config.inject-workspace-packages=true --filter @open-design/daemon \
      deploy --prod --offline daemon-deploy

    # pnpmConfigHook installs with --ignore-scripts, so the native addons are compiled here.
    export PATH="${nodejs_24}/lib/node_modules/npm/bin/node-gyp-bin:$PATH"
    for addon in better-sqlite3 node-pty; do
      dir=$(find daemon-deploy/node_modules/.pnpm -mindepth 3 -maxdepth 3 -type d -path "*/node_modules/$addon" -print -quit)
      if [ -z "$dir" ]; then
        echo "$addon is missing from the daemon's dependencies" >&2
        exit 1
      fi
      (cd "$dir" && node-gyp rebuild --release)
    done

    runHook postBuild
  '';

  # The daemon resolves its web UI and resource directories from the root above apps/daemon
  # (apps/daemon/src/server.ts), so they keep their places in the source tree.
  installPhase = ''
    runHook preInstall

    root=$out/lib/open-design
    mkdir -p $root/apps/web $root/assets $out/bin
    cp -r daemon-deploy $root/apps/daemon
    cp -r apps/web/out $root/apps/web/out
    cp -r skills design-systems design-templates craft prompt-templates data plugins $root/
    cp -r assets/frames assets/community-pets $root/assets/
    # Importing a design system from GitHub clones under <root>/.tmp.
    ln -s /tmp $root/.tmp

    # The daemon writes under its project root unless OD_DATA_DIR is set, and the store is read-only.
    makeWrapper ${nodejs_24}/bin/node $out/bin/od \
      --add-flags $root/apps/daemon/dist/cli.js \
      --set-default NODE_ENV production \
      --run 'export OD_DATA_DIR="''${OD_DATA_DIR:-$HOME/.od}"'

    runHook postInstall
  '';

  meta = {
    description = "Local-first, agent-native design tool (od daemon with its web UI)";
    homepage = "https://github.com/nexu-io/open-design";
    license = lib.licenses.asl20;
    maintainers = with lib.maintainers; [ takeokunn ];
    platforms = [
      "aarch64-darwin"
      "x86_64-linux"
    ];
    mainProgram = "od";
  };
})
