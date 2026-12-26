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
      description = "Pauses and resumes MPRIS players on command from Home Assistant over MQTT";
      mainProgram = "mpris-ha";
      platforms = [ "x86_64-linux" ];
    };
  }
)
