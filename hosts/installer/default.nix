# A bootable stick that lets an agent or another machine set up the one it is booted on, from anywhere: at boot it
# joins the owner's WireGuard hub and takes SSH by key. Nothing to type there, only a network cable.
#
#   nix build path:.#nixosConfigurations.installer.config.system.build.isoImage    the image, result/iso/*.iso
#
# Its key, the hub and who may log in are in the gitignored ./local.nix (see ./local.nix.example): the image holds
# the key, so it is neither published nor uploaded, and the hub drops that key once the machine is installed.
{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:
let
  cfg = config.installer;
  option = type: description: lib.mkOption { inherit type description; };
in
{
  imports = [
    (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix")
  ]
  ++ lib.optional (builtins.pathExists ./local.nix) ./local.nix;

  options.installer = {
    authorizedKeys = option (lib.types.listOf lib.types.str) "SSH public keys that may log in as root.";
    address = option lib.types.str "The stick's address in the hub's network.";
    privateKey = option lib.types.str "The stick's own WireGuard key.";
    hub = {
      publicKey = option lib.types.str "The hub's WireGuard public key.";
      endpoint = option lib.types.str "Where the hub listens, host:port.";
      network = option lib.types.str "The network reached through the hub.";
    };
  };

  config = {
    networking.hostName = "installer";
    networking.wireguard.interfaces.wg0 = {
      ips = [ "${cfg.address}/32" ];
      inherit (cfg) privateKey;
      peers = [
        {
          name = "hub";
          inherit (cfg.hub) publicKey endpoint;
          allowedIPs = [ cfg.hub.network ];
          persistentKeepalive = 25;
          # The name resolves only once the cable has a network: ask again until it does
          dynamicEndpointRefreshSeconds = 30;
          dynamicEndpointRefreshRestartSeconds = 5;
        }
      ];
    };

    # Keys only: the installer's own accounts have no password
    services.openssh.settings = {
      PermitRootLogin = lib.mkForce "prohibit-password";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
    users.users.root.openssh.authorizedKeys.keys = cfg.authorizedKeys;

    # A screen that sleeps or a machine that suspends would end the session
    systemd.targets = lib.genAttrs [ "sleep" "suspend" "hibernate" ] (_: {
      enable = false;
    });

    nix.settings.experimental-features = [
      "nix-command"
      "flakes"
    ];
    environment.systemPackages = with pkgs; [
      git
      ddrescue
      nvme-cli
      smartmontools
    ];
    system.stateVersion = "27.05";
  };
}
