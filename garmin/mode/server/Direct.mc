// The server build's stand-in for the direct build's data source (mode/direct-src/Direct.mc), so
// the shared code compiles. It is never run here (Mode.DIRECT is false), and it keeps the 600-odd
// lines of the real one out of the build everyone installs.
import Toybox.Lang;

(:background)
class Direct {
    function initialize(lite as Boolean, done as Method) {
    }

    function start() as Void {
    }
}
