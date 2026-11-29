import Quickshell
import Quickshell.Io
import QtQuick
import "Copy.js" as Copy
import "Probe.js" as Probe

// Copies text to the Wayland clipboard without the contents landing in a
// process argument (see Copy.js). Use as `CopyRunner { id: copy }` and call
// `copy.run(text)`.
Item {
  id: root

  // Like every other command, under timeout(1) (Probe.js, v0.5.1). wl-copy
  // forks the clipboard server into the background and exits at once, so the
  // deadline bounds only the copy itself, never the clipboard.
  function run(text) { Copy.run(proc, text, Probe.wrap(Probe.DEADLINE_MS.copy, Copy.argv())) }

  Process {
    id: proc
    property string stdinData: ""
    stdinEnabled: true
    onStarted: if (proc.stdinData !== "") { proc.write(proc.stdinData); proc.stdinData = "" }
    stdout: SplitParser { }
  }
}
