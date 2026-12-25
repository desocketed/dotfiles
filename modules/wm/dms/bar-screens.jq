# DMS's one bar on all screens becomes a bar per entry of $screens; other set-ups pass unchanged
(.barConfigs // [{
  id: "default", name: "Main Bar", enabled: true, position: 0, screenPreferences: ["all"],
  leftWidgets: ["launcherButton", "workspaceSwitcher", "focusedWindow"],
  centerWidgets: ["music", "clock", "weather"],
  rightWidgets: ["systemTray", "clipboard",
    {id: "sysmon", enabled: true, separator: "separate",
     metrics: [{device: "cpu", vals: ["usage"]}, {device: "memory", vals: ["used"]}]},
    "notificationButton", "battery", "controlCenterButton"]
}]) as $bars
| if ($bars | length) == 1 and (($bars[0].screenPreferences // ["all"]) | index("all")) != null then
    .displayNameMode = "model"
    | .barConfigs = [$screens | to_entries[] | .key as $i
        | $bars[0] + {screenPreferences: .value, showOnLastDisplay: ($i == 0), visible: true}
        + (if $i == 0 then {} else {id: "bar\($i)", name: "Bar \($i + 1)"} end)]
  else . end
