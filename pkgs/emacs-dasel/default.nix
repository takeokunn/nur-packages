{
  lib,
  emacsPackages,
  fetchFromGitHub,
}:

emacsPackages.trivialBuild rec {
  pname = "dasel";
  version = "0.1.1";

  src = fetchFromGitHub {
    owner = "takeokunn";
    repo = "dasel-el";
    rev = "v${version}";
    hash = "sha256-uXDi5wgWNaPLuhCG167lXRDJb3USPJZXjZhlR4pDLho=";
  };

  preBuild = ''
    rm -f consult-dasel.el
  '';

  meta = {
    description = "Emacs interface to dasel for querying and modifying structured data";
    homepage = "https://github.com/takeokunn/dasel-el";
    license = lib.licenses.gpl3Plus;
    maintainers = with lib.maintainers; [ takeokunn ];
    platforms = lib.platforms.all;
  };
}
