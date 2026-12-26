{ craneLib }:
let
  commonArgs = {
    src = craneLib.cleanCargoSource ./.;
    strictDeps = true;
  };
in
craneLib.buildPackage (
  commonArgs
  // {
    cargoArtifacts = craneLib.buildDepsOnly commonArgs;
    meta = {
      description = "Hides a DMS bar while its output's active Niri workspace has no windows";
      mainProgram = "dms-bar-autohide";
      platforms = [ "x86_64-linux" ];
    };
  }
)
