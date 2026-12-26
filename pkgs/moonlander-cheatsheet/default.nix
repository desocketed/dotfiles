{
  runCommand,
  python3,
  writeShellApplication,
  swayimg,
  procps,
  callPackage,
}:
let
  keyboardJson = callPackage ../moonlander-keyboard-json.nix { };
  # One SVG per layer, from the pinned keyboard.json and the keymap, so sheets cannot drift.
  sheets = runCommand "moonlander-cheatsheets" { nativeBuildInputs = [ python3 ]; } ''
    python3 ${./gen_svg.py} ${../moonlander-leds/tools/gen_labels.py} \
      ${keyboardJson} \
      ${../../qmk/keyboards/zsa/moonlander/keymaps/dsktd/keymap.c} $out
  '';
in
# moonlander-cheatsheet [LAYER]: open the layer's sheet (default pair), or close it if open.
writeShellApplication {
  name = "moonlander-cheatsheet";
  runtimeInputs = [
    swayimg
    procps
  ];
  text = ''
    pkill -f -- '--appid=moonlander-cheatsheet' && exit 0
    exec swayimg --appid=moonlander-cheatsheet "${sheets}/''${1:-pair}.svg"
  '';
  derivationArgs.passthru = { inherit sheets; };
}
