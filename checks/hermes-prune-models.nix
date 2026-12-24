# Regression test for hosts/bee/hermes-prune-models.py: the
# activation step that keeps providers.<name>.models in Hermes'
# config.yaml equal to the Nix declaration. The upstream module's
# config merge only ever adds keys, so without it retired models
# pile up (the live file held 46 entries for a 24-model list on
# 2026-12-22). Over a fixture with a stale model, a provider Nix
# declares nothing for, and unrelated settings: a dry run changes
# nothing, the real run removes exactly the stale key and keeps
# content, order and file mode, a clean file is not rewritten, a
# missing file is not created, and an empty declaration prunes
# nothing.
{ pkgs }:
let
  prunePython = pkgs.python3.withPackages (ps: [ ps.ruamel-yaml ]);
  prune = "${prunePython}/bin/python ${../hosts/bee/hermes-prune-models.py}";
in
pkgs.runCommand "hermes-prune-models" { } ''
  scratch="$(mktemp -d)"
  trap 'rm -rf "$scratch"' EXIT
  fail() { echo "FAIL: $*" >&2; exit 1; }

  cat >"$scratch/declared.json" <<'JSON'
  {"gloo": ["keep-c", "keep-a"], "absent": ["x"], "handmade": []}
  JSON
  cat >"$scratch/config.yaml" <<'YAML'
  model:
    provider: zai-coding
    default: glm-5.3
  auto_resume: yes
  verbose: off
  providers:
    zai:
      enabled: false
    zai-coding:
      api: https://api.z.ai/api/coding/paas/v4
      models:
        auto-1: {}
        auto-2:
          supports_vision: true
    gloo:
      api: https://platform.ai.gloo.com/ai/v2
      models:
        keep-a:
          supports_vision: true
        stale-b: {}
        keep-c: {}
    handmade:
      api: https://handmade.invalid
      models:
        own-model: {}
  YAML
  cat >"$scratch/verify.py" <<'PY'
  import sys
  from ruamel.yaml import YAML
  yaml = YAML(typ="safe", pure=True)
  yaml.version = (1, 1)
  with open(sys.argv[1]) as f:
      cfg = yaml.load(f)
  gloo = cfg["providers"]["gloo"]["models"]
  assert list(gloo) == ["keep-a", "keep-c"], gloo
  assert gloo["keep-a"] == {"supports_vision": True}, gloo
  assert list(cfg["providers"]["zai-coding"]["models"]) == ["auto-1", "auto-2"]
  assert cfg["providers"]["zai"] == {"enabled": False}
  assert list(cfg["providers"]["handmade"]["models"]) == ["own-model"]
  assert cfg["model"] == {"provider": "zai-coding", "default": "glm-5.3"}
  assert cfg["auto_resume"] is True and cfg["verbose"] is False
  PY

  cfg="$scratch/config.yaml"
  chmod 0640 "$cfg"
  cp "$cfg" "$scratch/pristine.yaml"

  msg="$(${prune} --dry-run "$scratch/declared.json" "$cfg")" || fail "dry run exited nonzero"
  case "$msg" in
    *"would remove 1 undeclared model(s): gloo/stale-b"*) ;;
    *) fail "dry run said: $msg" ;;
  esac
  cmp -s "$cfg" "$scratch/pristine.yaml" || fail "dry run changed the file"

  msg="$(${prune} "$scratch/declared.json" "$cfg")" || fail "prune exited nonzero"
  case "$msg" in
    *"removed 1 undeclared model(s): gloo/stale-b"*) ;;
    *) fail "prune said: $msg" ;;
  esac
  ${prunePython}/bin/python "$scratch/verify.py" "$cfg" || fail "content after prune"
  [ "$(stat -c %a "$cfg")" = 640 ] || fail "mode not preserved"
  [ -z "$(ls -A "$scratch" | grep '^\.config\.yaml\.')" ] || fail "temp file left behind"

  ino_after="$(stat -c %i "$cfg")"
  msg="$(${prune} "$scratch/declared.json" "$cfg")" || fail "second run exited nonzero"
  [ -z "$msg" ] || fail "clean file reported: $msg"
  [ "$(stat -c %i "$cfg")" = "$ino_after" ] || fail "clean file was rewritten"

  ${prune} "$scratch/declared.json" "$scratch/none.yaml" || fail "missing file exited nonzero"
  [ ! -e "$scratch/none.yaml" ] || fail "missing file was created"

  printf 'model:\n  default: x\n' >"$scratch/bare.yaml"
  msg="$(${prune} "$scratch/declared.json" "$scratch/bare.yaml")" || fail "no-providers file exited nonzero"
  [ -z "$msg" ] || fail "no-providers file reported: $msg"
  [ "$(cat "$scratch/bare.yaml")" = "$(printf 'model:\n  default: x')" ] || fail "no-providers file changed"

  rc=0
  ${prune} "$scratch/declared.json" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] || fail "usage error exited $rc, expected 2"

  echo "PASS: hermes-prune-models"
  touch "$out"
''
