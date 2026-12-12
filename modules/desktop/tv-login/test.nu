# Parser tests (dummy values only). From this directory:
#   nu -c 'source tv-login.nu; source test.nu'
use std/assert

assert equal (parse-entry "pw1\nlogin: a@b.c\n") { user: "a@b.c", pass: "pw1" }
assert equal (parse-entry "pw1\nUsername:   bob  \nnotes: x") { user: "bob", pass: "pw1" }
assert equal (parse-entry "pw1\nnotes: x\nuser: carl") { user: "carl", pass: "pw1" }
assert equal (parse-entry "pw1\nplainuser\nnotes: x") { user: "plainuser", pass: "pw1" }
assert equal (parse-entry "pw1\r\nlogin: a\r\n") { user: "a", pass: "pw1" }
assert equal (parse-entry "pw1\nurl: https://x\n") { user: "", pass: "pw1" }
assert equal (parse-entry "pw1\notpauth://totp/x?secret=Y\n") { user: "", pass: "pw1" }
assert equal (parse-entry "pw1") { user: "", pass: "pw1" }
assert equal (parse-entry "pw:1 x\nlogin: a") { user: "a", pass: "pw:1 x" }
assert equal (build-payload "dropout" { user: "u", pass: "p" }) "type dropout\nu\np\n"
print "ok"
