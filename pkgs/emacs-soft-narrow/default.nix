{
  lib,
  emacsPackages,
  fetchFromGitHub,
}:

emacsPackages.trivialBuild rec {
  pname = "soft-narrow";
  version = "1.2.1";

  src = fetchFromGitHub {
    owner = "takeokunn";
    repo = "soft-narrow";
    rev = "v${version}";
    hash = "sha256-kv2jDJlpd8UyF/3ZhcOg4/kxG91bcyT2CBNPbZ1tGD8=";
  };

  meta = {
    description = "Narrow-to-region with more eye-candy";
    homepage = "https://github.com/takeokunn/soft-narrow";
    license = lib.licenses.gpl3Plus;
    maintainers = with lib.maintainers; [ takeokunn ];
    platforms = lib.platforms.all;
  };
}
