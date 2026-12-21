// The default build: the watch gets its data from the Kakas server (ServerUrl), paired with a code.
// A "direct" build (direct.jungle, made by tools/direct.mjs) replaces this file with one that
// talks to kakas.org's Supabase straight from the watch, with a login compiled in.
import Toybox.Lang;

(:background, :glance)
module Mode {
    const DIRECT = false;
    const URL = "";
    const ANON = "";
    const SEED = "";
    // Simulator tests only: a short-lived access token and its user (tools/direct.mjs --test-access).
    const TEST_ACCESS = "";
    const TEST_UID = "";
}
