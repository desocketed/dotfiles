{
  lib,
  buildGoModule,
  fetchgit,
}:
buildGoModule {
  pname = "niri-autoselect-portal";
  version = "0.1.0-unstable-2026-10-08";
  src = fetchgit {
    url = "https://codeberg.org/debugloop/niri-autoselect-portal.git";
    rev = "3f76d286041aa25b14feb29b5a5570c0e8b40594";
    hash = "sha256-KP9NEPojdjV1XwGatplmPHOuUuv1+8cBCgqkaZ+yB4c=";
  };
  # Dependencies are vendored in the repository.
  vendorHash = null;
  env.CGO_ENABLED = 0;
  meta = {
    description = "ScreenCast portal backend for niri that always picks the Dynamic Cast Target, without a dialog";
    homepage = "https://codeberg.org/debugloop/niri-autoselect-portal";
    license = lib.licenses.gpl3Only;
    mainProgram = "niri-autoselect-portal";
    platforms = lib.platforms.linux;
  };
}
