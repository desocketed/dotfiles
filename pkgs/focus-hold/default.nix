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
      description = "Keeps Niri's focus on a window matching a hold rule while it is open";
      mainProgram = "focus-hold";
      platforms = [ "x86_64-linux" ];
    };
  }
)
