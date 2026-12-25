#!/usr/bin/env nu
# tv-login: type a streaming login from `pass` into the focused app window on the settop.
#
# pass entry `streaming/<service>` (<service> = apple-tv | hbo-max | dropout):
#   line 1          the password (pass's own convention)
#   `login:` field  the username; `user:` and `username:` also work. Without a field, line 2
#                   is the username when it is a plain line (no `key: value`).
#   other lines     ignored (notes, otp urls, ...)
# Example:
#   hunter2
#   login: cal@example.com
#
# The login travels on ssh stdin only (never an argument or env var) to the settop's forced
# command tv-login-recv, which types username, Tab, password, Enter into the focused window
# when its app-id is <service>. Nothing is printed or logged here.

# Split `pass show` output into {user, pass}. Pure, so it can be tested.
def parse-entry [text: string]: nothing -> record<user: string, pass: string> {
    let lines = $text | lines | each { str replace -r '\r$' '' }
    let pass = $lines | get -o 0 | default ''
    let rest = $lines | skip 1
    let field = $rest | parse -r '^(?i)(?:login|username|user)\s*:\s*(?<v>.*?)\s*$' | get -o 0.v
    let user = if $field != null {
        $field
    } else {
        let l2 = $rest | get -o 0 | default '' | str trim
        if ($l2 | is-empty) or ($l2 =~ '^\S+\s*:\s') or ($l2 =~ '^otpauth:') { '' } else { $l2 }
    }
    { user: $user, pass: $pass }
}

# The three stdin lines the receiver expects.
def build-payload [service: string, entry: record<user: string, pass: string>]: nothing -> string {
    [$"type ($service)" $entry.user $entry.pass ""] | str join "\n"
}

def main [
    service: string  # apple-tv, hbo-max or dropout
    --host: string   # settop address
    --user: string   # ssh user on the settop
    --key: string    # restricted ssh key (forced to tv-login-recv)
] {
    if $service not-in [apple-tv hbo-max dropout] {
        error make --unspanned { msg: $"unknown service '($service)' (apple-tv, hbo-max, dropout)" }
    }
    let shown = do { ^pass show $"streaming/($service)" } | complete
    if $shown.exit_code != 0 {
        error make --unspanned { msg: $"pass: no streaming/($service) entry (or gpg failed)" }
    }
    let entry = parse-entry $shown.stdout
    if ($entry.pass | is-empty) { error make --unspanned { msg: "pass entry has an empty first line" } }
    let payload = build-payload $service $entry
    $payload | ^ssh -T -i $key -o IdentitiesOnly=yes -o BatchMode=yes $"($user)@($host)"
}
