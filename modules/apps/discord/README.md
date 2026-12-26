# Discord

`modules.discord.enable`: Discord as a Firefox app (the `discord` desktop entry).

## Quest filter for the native client (`modules.discord.phoenixNoQuests.enable`)

The native client (Phoenix, started by `/usr/bin/discord`) shows Quest banners even with Quests
turned off in its settings. This option hides the ones it fetches over REST. It is on for the
desktop host only (`hosts/desktop.nix`). Altering the client's traffic is against Discord's Terms
of Service; that risk is accepted.

The desktop runs NixOS, without `/usr/bin/discord`: `command` there is the launcher of
`pkgs/discord-bootstrap`. Read it wherever this file says `/usr/bin/discord`; to start the client
without the filter, run that package's `bin/discord` from the store (`command`'s value).

Parts:

- `discord-noquests.service` (user unit, `pkgs/discord-noquests`): an HTTP proxy on
  `127.0.0.1:18474`. It decrypts only `discord.com` (and `ptb.`, `canary.`, `discordapp.com`),
  answers every `/api/v<n>/quests...` request with an empty result, and relays all other requests
  unchanged. Every other host, the gateway websocket (`gateway.discord.gg`) among them, is a blind
  TCP tunnel: the proxy never reads it.
- A CA made on the first start in `~/.local/state/discord-noquests/` (`ca.key`, `ca.pem`, mode
  600, never in this repository). Its name constraints let it sign for `discord.com` and
  `discordapp.com` only. `bundle.pem` beside it is the system roots plus this CA, rewritten on
  every start.
- A `discord` command ahead of `/usr/bin/discord` on PATH, and the desktop entry "Discord
  (Phoenix, no Quests)". It sets the proxy variables and `SSL_CERT_FILE=bundle.pem` for the client
  alone, then runs `/usr/bin/discord`. When the proxy is not running it starts Discord without the
  filter and says so in a notification.

### Test

1. Switch, then check the proxy: `systemctl --user status discord-noquests`.
2. Quit Discord completely (tray too), start it with `discord` or the "Discord (Phoenix, no
   Quests)" entry.
3. Chat loads and works as before.
4. `journalctl --user -u discord-noquests -f` shows lines such as
   `blocked GET /api/v9/quests/@me`. Only the method and path of blocked requests are logged.

If the log stays empty the client ignores the proxy variables. If the client cannot log in or load
anything it does not trust `SSL_CERT_FILE` (or pins certificates): turn the filter off.

### Disable

- Once: run `/usr/bin/discord` directly.
- For good: set `modules.discord.phoenixNoQuests.enable = false` in `hosts/desktop.nix` and switch.
  The CA stays in `~/.local/state/discord-noquests/`; delete that directory to remove it.

### Limits

- Quests the gateway pushes (`QUEST_*` dispatches on the websocket) are not blocked: the gateway
  is never decrypted. A banner that still appears most likely comes from there.
- The empty answer is one JSON object for every Quest endpoint
  (`{"quests":[],"excluded_quests":[],"quest_enrollment_blocked_until":null}`). An endpoint that
  expects another shape gets a parse error in the client instead of an empty list.
