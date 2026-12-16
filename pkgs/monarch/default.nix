# monarch — read-only Monarch Money CLI on every coding host.
#
# Engine: robcerda/monarch-mcp-server (MIT), pinned below and built from
# nixpkgs' Python set. It owns auth, the api.monarch.com compatibility layer
# (`monarch_auth.py`), and the GraphQL queries. Our `monarch.py` is a
# table-driven argparse front-end that imports the engine's tool functions
# and awaits them directly: no MCP server, no JSON-RPC.
#
# Session: the engine reads `~/.monarch-mcp-server/token`. The `monarch`
# wrapper runs it with a throwaway HOME whose token links to the agenix
# secret (`/run/agenix/monarch-session`, modules/monarch.nix), so every host
# uses the one session in secrets/monarch-session.age. The system keyring is
# disabled so think's GNOME keyring cannot shadow it.
#
# Commands:
#   monarch                  the read-only CLI (agents + humans)
#   monarch-login            upstream login_setup.py with the real HOME;
#                            writes ~/.monarch-mcp-server/token
#   monarch-session-encrypt  re-encrypts that token into
#                            secrets/monarch-session.age in a cn checkout
#
# Bump: when Monarch breaks the API, the fix lands upstream. Update `rev` and
# `hash` below (nix flake prefetch github:robcerda/monarch-mcp-server/<rev>),
# and `mmcVersion`/`mmcHash` (GitHub tag) if upstream raises its monarchmoneycommunity floor.
{
  lib,
  python3,
  fetchFromGitHub,
  cacert,
  age,
  writeShellApplication,
  symlinkJoin,
  # Set by modules/monarch.nix to the agenix path.
  sessionFile ? "/run/agenix/monarch-session",
}:

let
  rev = "c0681bc0544f8a8401a32ea75137dedc0e24a765"; # 2026-12-13
  hash = "sha256-oZUtcP9n+Rcx1YKQCZEA+AOm/Ky41bdL7G/Xq2WrV44=";

  # Upstream requires >= 1.7.1; nixpkgs 26.11 ships 1.6.0.
  mmcVersion = "1.7.1";
  mmcHash = "sha256-K212GU0TxiC/S1DCVIxfYIs+8ydQOzTLoehwpFeB1uc=";

  # Public age/SSH recipients for secrets/monarch-session.age (single source of truth).
  ageRecipientArgs = lib.concatMapStringsSep " " (
    r: "-r ${lib.escapeShellArg r}"
  ) (import ../../secrets/secrets.nix)."monarch-session.age".publicKeys;

  src = fetchFromGitHub {
    owner = "robcerda";
    repo = "monarch-mcp-server";
    inherit rev hash;
  };

  python = python3.override {
    self = python;
    packageOverrides = pyself: pysuper: {
      monarchmoneycommunity = pysuper.monarchmoneycommunity.overridePythonAttrs (_: {
        version = mmcVersion;
        # GitHub tag rather than the sdist: the sdist lacks test helpers.
        src = fetchFromGitHub {
          owner = "bradleyseanf";
          repo = "monarchmoneycommunity";
          tag = "v${mmcVersion}";
          hash = mmcHash;
        };
        # 1.7.1 pins gql==4.4.0, which drags in a pre-release graphql-core.
        # The only newer API it uses (GraphQLRequest) exists unchanged in
        # nixpkgs' gql 4.0.0, and the sdist's own test suite (run here)
        # passes against it.
        pythonRelaxDeps = [ "gql" ];
      });
    };
  };

  engine = python.pkgs.buildPythonPackage {
    pname = "monarch-mcp-server";
    version = "0.1.0-unstable-${builtins.substring 0 7 rev}";
    pyproject = true;
    inherit src;
    build-system = [ python.pkgs.setuptools ];
    dependencies = with python.pkgs; [
      mcp
      monarchmoneycommunity
      gql
      keyring
      python-dotenv
      pydantic
    ];
    # Upstream's suite mocks the API; run it so a dependency mismatch fails
    # the build instead of the first agent call.
    nativeCheckInputs = with python.pkgs; [
      pytestCheckHook
      pytest-asyncio
    ];
    pythonImportsCheck = [ "monarch_mcp_server" ];
    meta.license = lib.licenses.mit;
  };

  env = python.withPackages (_: [ engine ]);

  commonEnv = ''
    export SSL_CERT_FILE=${cacert}/etc/ssl/certs/ca-bundle.crt
    # Fail backend: the engine's keyring probe fails and it uses the token file.
    export PYTHON_KEYRING_BACKEND=keyring.backends.fail.Keyring
  '';

  monarch = writeShellApplication {
    name = "monarch";
    text = ''
      ${commonEnv}
      export MONARCH_MCP_READ_ONLY=1
      session="''${MONARCH_SESSION_FILE:-${sessionFile}}"
      # Help needs no session.
      case "''${1:-}" in
        "" | -h | --help) exec ${env}/bin/python ${./monarch.py} "$@" ;;
      esac
      if [ ! -r "$session" ]; then
        echo "monarch: no Monarch session at $session (agenix secret monarch-session;" \
          "see the monarch skill, 'Auth failures')" >&2
        exit 1
      fi
      # Private HOME: the engine only knows ~/.monarch-mcp-server/token.
      home="$(mktemp -d "''${TMPDIR:-/tmp}/monarch.XXXXXX")"
      trap 'rm -rf "$home"' EXIT
      mkdir -m 700 "$home/.monarch-mcp-server"
      ln -s "$(realpath "$session")" "$home/.monarch-mcp-server/token"
      HOME="$home" ${env}/bin/python ${./monarch.py} "$@"
    '';
  };

  monarchLogin = writeShellApplication {
    name = "monarch-login";
    text = ''
      ${commonEnv}
      echo "monarch-login: writes ~/.monarch-mcp-server/token; afterwards run" \
        "monarch-session-encrypt to update the shared session." >&2
      exec ${env}/bin/python ${src}/login_setup.py "$@"
    '';
  };

  monarchSessionEncrypt = writeShellApplication {
    name = "monarch-session-encrypt";
    runtimeInputs = [ age ];
    text = ''
      repo="''${1:-$HOME/Code/cn}"
      token="$HOME/.monarch-mcp-server/token"
      [ -r "$token" ] || { echo "no $token — run monarch-login first" >&2; exit 1; }
      [ -f "$repo/secrets/secrets.nix" ] || { echo "$repo is not a cn checkout" >&2; exit 1; }
      age ${ageRecipientArgs} -o "$repo/secrets/monarch-session.age" "$token"
      echo "updated $repo/secrets/monarch-session.age — commit it and open a cn PR;" \
        "deploy delivers it to bee and bees, think applies it with nixos-rebuild." >&2
      echo "Until then: MONARCH_SESSION_FILE=$token monarch auth-status" >&2
    '';
  };
in
symlinkJoin {
  name = "monarch-${engine.version}";
  paths = [
    monarch
    monarchLogin
    monarchSessionEncrypt
  ];
  passthru = { inherit engine; };
  meta = {
    description = "Read-only Monarch Money CLI (monarch-mcp-server engine)";
    mainProgram = "monarch";
    platforms = lib.platforms.linux;
  };
}
