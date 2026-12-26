{
  lib,
  emacsPackages,
  fetchFromGitHub,
}:

emacsPackages.trivialBuild rec {
  pname = "doclive";
  version = "1.4.0";

  src = fetchFromGitHub {
    owner = "takeokunn";
    repo = "doclive";
    rev = "v${version}";
    hash = "sha256-qDVxDAZW7Ibu0w2CkuRVLAi1ELNC1bgn2w3KHLOnBVM=";
  };

  packageRequires = [ emacsPackages.org ];

  meta = with lib; {
    description = "Fast Markdown and Org preview for AI docs";
    homepage = "https://github.com/takeokunn/doclive";
    license = licenses.gpl3Plus;
    maintainers = with maintainers; [ takeokunn ];
    platforms = platforms.all;
  };
}
