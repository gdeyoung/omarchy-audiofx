// Argv-safe clipboard writes: text rides stdin as one base64 line and never
// appears in a process argument (ps/journald-safe).
.pragma library

function argv() {
  return ["sh", "-c",
    'IFS= read -r b64; printf "%s" "$b64" | base64 -d | exec wl-copy -t text/plain;charset=utf-8',
    "sh"]
}

// command is what to run: argv(), or that argv under a deadline — CopyRunner
// wraps it in timeout(1) (Probe.js).
function run(proc, text, command) {
  if (text === undefined || text === "") return
  proc.command = command || argv()
  proc.stdinData = Qt.btoa(unescape(encodeURIComponent(text))) + "\n"
  proc.running = true
}
