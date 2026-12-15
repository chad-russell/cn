# publish-artifact — fleet-wide client for artifacts.internal.crussell.io.
#
# Uploads a file or folder to the artifacts server's POST /-/publish
# endpoint (hosts/bee/artifacts-server.py) and prints the shareable URL, so
# agents on bee, bees, and think publish the same way. Stdlib-only Python;
# installed on every coding host by modules/ai-harnesses.nix.
{
  lib,
  python3,
  runCommand,
}:

runCommand "publish-artifact"
  {
    nativeBuildInputs = [ python3 ];
    meta = {
      description = "Publish a file or folder to artifacts.internal.crussell.io";
      mainProgram = "publish-artifact";
      platforms = lib.platforms.linux;
    };
  }
  ''
    install -Dm755 ${./publish-artifact.py} $out/bin/publish-artifact
    substituteInPlace $out/bin/publish-artifact \
      --replace-fail '#!/usr/bin/env python3' '#!${python3}/bin/python3'
    # Fail the build, not the agent, on a syntax error.
    python3 -m py_compile $out/bin/publish-artifact
  ''
