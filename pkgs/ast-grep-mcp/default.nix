{
  lib,
  python313Packages,
  fetchFromGitHub,
  ast-grep,
}:

python313Packages.buildPythonApplication {
  pname = "sg-mcp";
  version = "unstable-2026-12-19";

  pyproject = true;

  src = fetchFromGitHub {
    owner = "ast-grep";
    repo = "ast-grep-mcp";
    rev = "db0ab0969b4f7e69f6a6fc4362313008a5811db1";
    hash = "sha256-2vNvKrdrrS5k/DA0G8yMvTmvoCLhu8UN+IGzB0QHTM8=";
  };

  postPatch = ''
    echo "" >> pyproject.toml
    echo '[build-system]' >> pyproject.toml
    echo 'requires = ["setuptools"]' >> pyproject.toml
    echo 'build-backend = "setuptools.build_meta"' >> pyproject.toml
    echo "" >> pyproject.toml
    echo '[tool.setuptools]' >> pyproject.toml
    echo 'py-modules = ["main"]' >> pyproject.toml
  '';

  # Upstream pins exact versions with uv; nixpkgs moves them independently.
  pythonRelaxDeps = true;

  build-system = with python313Packages; [ setuptools ];

  dependencies = with python313Packages; [
    pydantic
    pyyaml
    mcp
  ];

  makeWrapperArgs = [
    "--prefix"
    "PATH"
    ":"
    (lib.makeBinPath [ ast-grep ])
  ];

  meta = {
    description = "MCP server providing structural code search via ast-grep";
    homepage = "https://github.com/ast-grep/ast-grep-mcp";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ takeokunn ];
    mainProgram = "ast-grep-server";
    platforms = lib.platforms.unix;
  };
}
