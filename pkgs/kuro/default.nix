{
  lib,
  fetchFromGitHub,
  rustPlatform,
}:

rustPlatform.buildRustPackage rec {
  pname = "kuro";
  version = "1.2.0";

  src = fetchFromGitHub {
    owner = "takeokunn";
    repo = "kuro";
    rev = "v${version}";
    hash = "sha256-lHR+uG2zD5nA5gjrHyfPHQps7TcNrYnJo3gwNHeZsVk=";
  };

  cargoHash = "sha256-PnDYkdsw70Xp/OiAclPC8DQzOwtEnGwrizwmYfnOU8s=";

  cargoBuildFlags = [
    "-p"
    "kuro-core"
    "--lib"
  ];

  doCheck = false;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib"
    if [[ "$(uname -s)" == "Darwin" ]]; then
      module="libkuro_core.dylib"
    else
      module="libkuro_core.so"
    fi
    built_module="$(find target -name "$module" -print -quit)"
    cp "$built_module" "$out/lib/$module"

    runHook postInstall
  '';

  meta = with lib; {
    description = "Kuro terminal emulator module for Emacs";
    homepage = "https://github.com/takeokunn/kuro";
    license = licenses.mit;
    platforms = platforms.all;
    maintainers = with lib.maintainers; [ takeokunn ];
  };
}
