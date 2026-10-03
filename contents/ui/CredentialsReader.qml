import QtQuick
import org.kde.plasma.plasma5support as Plasma5Support

// The widget's only shell access: `cat <credentials file>` for each account.
//
// One DataSource serves every account. The Plasma5Support executable engine
// keys sources by command string and every DataSource on the shared engine
// keeps a permanent property per unique name it ever sees, so the set of
// names MUST stay small and fixed (issues/001). Here it is exactly one name
// per configured credentials path, and never carries data.
QtObject {
    id: reader

    // command string -> [Account, ...] waiting on it
    property var pending: ({})

    function read(account) {
        var cmd = "cat " + account.folder + "/" + account.credentialsFile + " 2>/dev/null"
        if (!pending[cmd]) pending[cmd] = []
        if (pending[cmd].indexOf(account) < 0) pending[cmd].push(account)
        source.connectSource(cmd)
    }

    function forget(account) {
        for (var cmd in pending) {
            var i = pending[cmd].indexOf(account)
            if (i >= 0) pending[cmd].splice(i, 1)
        }
    }

    property Plasma5Support.DataSource source: Plasma5Support.DataSource {
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) {
            var stdout = data["stdout"] || ""
            disconnectSource(sourceName)
            var waiting = reader.pending[sourceName] || []
            reader.pending[sourceName] = []
            for (var i = 0; i < waiting.length; i++)
                waiting[i].onCredentialsRead(stdout)
        }
    }
}
