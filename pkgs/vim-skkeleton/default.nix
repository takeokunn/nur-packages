{
  lib,
  vimUtils,
  fetchFromGitHub,
}:

vimUtils.buildVimPlugin {
  pname = "skkeleton";
  version = "unstable-2026-12-12";

  src = fetchFromGitHub {
    owner = "vim-skk";
    repo = "skkeleton";
    rev = "b2f300fe35883a2c723cc791708dd29375ed77db";
    hash = "sha256-89/pR1eLBf9nWJ7apfYql/z5p+gq7ipj00VBtWvgWpE=";
  };

  meta = {
    description = "SKK implements for Vim/Neovim with denops.vim";
    homepage = "https://github.com/vim-skk/skkeleton";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ takeokunn ];
    platforms = lib.platforms.all;
  };
}
