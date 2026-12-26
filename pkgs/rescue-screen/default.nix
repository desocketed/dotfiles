{
  lib,
  oniguruma,
  pkg-config,
  rustPlatform,
}:
rustPlatform.buildRustPackage {
  pname = "rescue-screen";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./src
    ];
  };
  cargoLock.lockFile = ./Cargo.lock;
  # rich-rs highlights code with it
  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ oniguruma ];
  meta.mainProgram = "rescue-screen";
}
