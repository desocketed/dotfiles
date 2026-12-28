# Penpot, the design tool, for this computer alone: http://localhost:9001, without a login.
#
# Off until `penpot` starts it (and opens the browser); `penpot stop` ends it and frees its memory.
# The designs stay in the podman volumes penpot-postgres and penpot-assets.
#
# Penpot has no switch for "no accounts": a page of ours in its web server signs every browser in
# to one local account, made on the first visit (auto-sign-in.html). That is only fit for a port
# nobody else reaches, so it listens on 127.0.0.1 and nothing here is a secret.
{
  pkgs,
  config,
  lib,
  ...
}:
let
  cfg = config.modules.penpot;
  version = "2.20.0";
  uri = "http://localhost:${toString cfg.port}";

  shared = {
    # Registration stays on: the sign-in page makes the account with it
    PENPOT_FLAGS = lib.concatStringsSep " " [
      "disable-email-verification"
      "disable-secure-session-cookies"
      "disable-telemetry"
      "disable-onboarding"
      "disable-admin-console"
    ];
    PENPOT_PUBLIC_URI = uri;
    PENPOT_SECRET_KEY = "only-reachable-from-this-computer";
  };
  redis = "redis://penpot-valkey/0";

  # What every part has in common: started and stopped with penpot.target, on Penpot's own network
  part =
    {
      memory,
      after ? [ ],
      extra ? { },
      ...
    }@def:
    lib.recursiveUpdate
      {
        autoStart = false;
        network = "penpot.network";
        extraPodmanArgs = [ "--memory=${memory}" ];
        extraConfig = lib.recursiveUpdate {
          Unit = {
            PartOf = [ "penpot.target" ];
            Wants = map (n: "podman-penpot-${n}.service") after;
            After = map (n: "podman-penpot-${n}.service") after;
          };
          Service = {
            # The first start downloads the images
            TimeoutStartSec = 1800;
            # Ended by a stop, not failed
            SuccessExitStatus = "143";
          };
        } extra;
      }
      (
        removeAttrs def [
          "memory"
          "after"
          "extra"
        ]
      );

  # Started only once it answers, so that the server does not come up before its database
  healthy = cmd: {
    Container = {
      HealthCmd = cmd;
      HealthInterval = "2s";
      HealthStartPeriod = "60s";
      Notify = "healthy";
    };
  };

  penpot = pkgs.writeShellApplication {
    name = "penpot";
    runtimeInputs = [
      pkgs.curl
      pkgs.xdg-utils
    ];
    text = ''
      case "''${1:-start}" in
        start)
          echo "Starting Penpot (the first time it downloads its images, which takes a while)..."
          systemctl --user start penpot.target
          for _ in $(seq 90); do
            if curl -fsS -o /dev/null ${uri}/readyz 2>/dev/null; then
              echo "Ready: ${uri}"
              exec xdg-open ${uri}
            fi
            sleep 1
          done
          echo "No answer yet; see: journalctl --user -u podman-penpot-backend" >&2
          exit 1
          ;;
        stop) systemctl --user stop penpot.target ;;
        *)
          echo "usage: penpot [start|stop]" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  options.modules.penpot = {
    enable = lib.mkEnableOption "a local Penpot without a login, started by hand";
    port = lib.mkOption {
      type = lib.types.port;
      default = 9001;
      description = "The port on 127.0.0.1 it answers on.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ penpot ];

    # Neomoon's sessions start and stop it as their service "penpot"
    programs.neomoon.hostServices.penpot = {
      unit = "penpot.target";
      inherit (cfg) port;
    };

    systemd.user.targets.penpot.Unit = {
      Description = "Penpot";
      Wants = map (n: "podman-penpot-${n}.service") [
        "frontend"
        "backend"
        "exporter"
        "postgres"
        "valkey"
      ];
    };

    services.podman = {
      enable = true;
      networks.penpot.autoStart = false;
      containers = {
        penpot-frontend = part {
          image = "docker.io/penpotapp/frontend:${version}";
          memory = "256m";
          # Its web server ends at once when it cannot find their names
          after = [
            "backend"
            "exporter"
          ];
          ports = [ "127.0.0.1:${toString cfg.port}:8080" ];
          volumes = [
            "penpot-assets:/opt/data/assets"
            "${./http.conf}:/etc/nginx/overrides/http.d/auto-sign-in.conf:ro"
            "${./server.conf}:/etc/nginx/overrides/server.d/auto-sign-in.conf:ro"
            "${./location.conf}:/etc/nginx/overrides/location.d/auto-sign-in.conf:ro"
            "${./auto-sign-in.html}:/etc/nginx/overrides/pages/auto-sign-in.html:ro"
          ];
          environment = shared // {
            # One user: by default it reserves memory for 65535 connections on every CPU
            PENPOT_HTTP_SERVER_WORKER_PROCESSES = 2;
            PENPOT_HTTP_SERVER_WORKER_CONNECTIONS = 1024;
          };
        };
        penpot-backend = part {
          image = "docker.io/penpotapp/backend:${version}";
          memory = "1536m";
          after = [
            "postgres"
            "valkey"
          ];
          volumes = [ "penpot-assets:/opt/data/assets" ];
          environment = shared // {
            PENPOT_DATABASE_URI = "postgresql://penpot-postgres/penpot";
            PENPOT_DATABASE_USERNAME = "penpot";
            PENPOT_DATABASE_PASSWORD = "penpot";
            PENPOT_REDIS_URI = redis;
            PENPOT_OBJECTS_STORAGE_BACKEND = "fs";
            PENPOT_OBJECTS_STORAGE_FS_DIRECTORY = "/opt/data/assets";
            PENPOT_TELEMETRY_ENABLED = "false";
            JVM_OPTS = "-Xmx768m";
          };
        };
        # Renders the exports (PNG, SVG, PDF)
        penpot-exporter = part {
          image = "docker.io/penpotapp/exporter:${version}";
          memory = "1g";
          after = [ "valkey" ];
          environment = shared // {
            PENPOT_INTERNAL_URI = "http://penpot-frontend:8080";
            PENPOT_REDIS_URI = redis;
          };
        };
        penpot-postgres = part {
          image = "docker.io/library/postgres:15";
          memory = "512m";
          volumes = [ "penpot-postgres:/var/lib/postgresql/data" ];
          environment = {
            POSTGRES_INITDB_ARGS = "--data-checksums";
            POSTGRES_DB = "penpot";
            POSTGRES_USER = "penpot";
            POSTGRES_PASSWORD = "penpot";
          };
          # Over TCP: while it sets itself up the first time it answers on its socket only
          extra = lib.recursiveUpdate (healthy "pg_isready -h 127.0.0.1 -U penpot") {
            # Its fast shutdown
            Container.StopSignal = "SIGINT";
          };
        };
        penpot-valkey = part {
          image = "docker.io/valkey/valkey:8.1";
          memory = "192m";
          environment.VALKEY_EXTRA_FLAGS = "--maxmemory 128mb --maxmemory-policy volatile-lfu";
          extra = healthy "valkey-cli ping";
        };
      };
    };
  };
}
