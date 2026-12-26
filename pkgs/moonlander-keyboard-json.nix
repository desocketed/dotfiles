# The one file of the pinned QMK tree the profiles read, fetched alone: the whole qmk_firmware input
# is about 1 GB of history and only the firmware build needs it. The rev is flake.lock's, read
# without fetching the input; it is in the name, so a moved pin fetches again and fails on the old
# hash instead of keeping the old file
{ fetchurl }:
let
  inherit ((builtins.fromJSON (builtins.readFile ../flake.lock)).nodes.qmk_firmware.locked) rev;
in
fetchurl {
  name = "moonlander-keyboard-${rev}.json";
  url = "https://raw.githubusercontent.com/qmk/qmk_firmware/${rev}/keyboards/zsa/moonlander/keyboard.json";
  hash = "sha256-jcNQlR/WSwpjV2Noxcwr+iS+2EZT+2vM/BK8pGyb7SM=";
}
