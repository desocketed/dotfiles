{ buildGoModule }:
buildGoModule {
  pname = "discord-noquests";
  version = "0.1.0";
  src = ./.;
  # Standard library only
  vendorHash = null;
  meta = {
    description = "Local proxy that answers Discord's Quest REST endpoints with an empty result";
    mainProgram = "discord-noquests";
    platforms = [ "x86_64-linux" ];
  };
}
