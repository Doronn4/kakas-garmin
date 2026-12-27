// The background's part of the roll call (Roll.mc): sends a count made without the phone once it
// is back, also when the app is closed. Not on the older watches, where the glance loads the
// background's code too and has no memory left: there the count is sent when the app opens.
import Toybox.Application;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.Time;

(:background, :fullcolor)
module RollSend {
    // Is there a count that the server does not have yet? Not if an answer
    // waits for the app ("rca"), or the app has to check whose team it is ("rcd").
    function waiting() as Boolean {
        var q = Application.Storage.getValue("rcq");
        return q instanceof Dictionary && Application.Storage.getValue("rca") == null && Application.Storage.getValue("rcd") == null
            && Time.now().value() - (q.get("t") as Number) < 43200;
    }
}

(:background, :fullcolor)
class RollService extends KakasService {
    private var _q = null;

    function initialize() {
        KakasService.initialize();
    }

    function onTemporalEvent() as Void {
        // With the app open, the app sends what was just changed.
        if (!RollSend.waiting() || Store.token() == null || !Store.online()
            || Time.now().value() - ((Application.Storage.getValue("rcq") as Dictionary).get("t") as Number) < 10) {
            KakasService.onTemporalEvent();
            return;
        }
        var q = Application.Storage.getValue("rcq") as Dictionary;
        q.put("now", Time.now().value());
        _q = q;
        Communications.makeWebRequest(
            Store.server() + "/watch/rollcall",
            q,
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => { "Authorization" => "Bearer " + Store.token(), "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onRoll)
        );
    }

    // The app takes the answer in (Roll.settle()). Then the run goes on as always.
    function onRoll(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (code == 200 && data instanceof Dictionary) {
            Application.Storage.setValue("rca", { "q" => _q, "a" => data } as Dictionary<String, Application.PropertyValueType>);
        }
        _q = null;
        KakasService.onTemporalEvent();
    }
}
