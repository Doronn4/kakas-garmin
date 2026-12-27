# Kakas

Access to kakas.org for Claude (read-only) and for Garmin watches (read-only, but for the team's
roll call). User-facing docs are in Hebrew:
[README.md](README.md) (for the people who use the app), [server/README.md](server/README.md),
[garmin/README.md](garmin/README.md), [docs/releasing.md](docs/releasing.md).

- `server/`: a Cloudflare Worker (TypeScript). It is an MCP connector for Claude (OAuth, `/mcp`) and
  the watch's backend (`/watch/*`). It reads kakas.org's Supabase as the signed-in user. The one thing it
  writes is the team's roll call, counted on the watch (`src/rollcall.ts`).
- `garmin/`: a Connect IQ widget (Monkey C) for the Forerunner 70, 165, 170, 245 Music, 265, 265S,
  645 Music, 745, 945 and 965,
  the Venu 2, 2S and Sq 2, and the vívoactive 5 and 6 (and their Music editions). It has a glance
  (the event now or next, and what is open), a home screen (the event now or next, open items and
  messages, in five styles to pick from), the day's schedule as a native menu, and a scrolling
  screen for the other two.

Live server: `https://kakas-mcp.doronm.workers.dev` (also `ServerUrl` in
`garmin/resources/settings/properties.xml`; keep it there).

## Rules

- Never commit a developer key (`*.der`), `garmin/bin/`, or `*.prg`. The key lives outside the repo,
  e.g. `%USERPROFILE%\.garmin\developer_key.der`.
- Deploying `server/` changes the live service for every user, and so does a store release. Both go
  through the Release workflow (see Releases below), which starts by itself on every merge to `main`.
  Never merge, start it in `release` mode or run `wrangler deploy` by hand unless the owner asks.
- `main` takes only pull requests, approved by the owner. That approval is the only one before
  users get the change, so never loosen the "Protect main" rule or `CODEOWNERS`.
- A watch pairing code (from kakas.org) is as good as a login. Never ask anyone to paste one into a
  chat. Don't complete pairing in the simulator unless asked.
- Regenerate fonts only with `garmin/tools/make_font.py` (see Fonts below).

## Server

```sh
cd server
npm install
npm run check        # tsc
npx wrangler dev     # local
npx wrangler deploy  # needs `npx wrangler login`, Node >= 22.19
npx wrangler tail --format pretty   # live logs
```

The local end-to-end tests run against a mock Supabase: see "בדיקה מקומית" in `server/README.md`
(`test/mock-supabase.mjs`, `test/wrangler.test.jsonc`, `test/e2e.mjs`, `test/watch-e2e.mjs`,
`test/rollcall-e2e.mjs`, `test/many-users.mjs`). `many-users.mjs` signs in and pairs 60 users at once and checks each one
gets only their own data, also while every account refreshes; in the mock, a refresh token
starting `rt-u7-` belongs to user 7 ("User 7"). The
mock's refresh tokens are single use, like the real ones, and `POST /__config?expires_in=60` makes
every request refresh first. Pages also need a real browser check: the scripted tests send no
`Origin` header.

- `src/index.ts`: OAuth provider, the sign-in and consent routes, `/mcp`, and the routing to the
  watch endpoints.
- `src/account.ts`: the `Account` Durable Object, one per user (named by Supabase user id). It
  holds the user's single kakas.org session, which Claude and all their watches share. Supabase
  refresh tokens are single use, so only this object refreshes, one refresh at a time. Also the
  `__Host-kk` cookie that remembers a signed-in browser (KV `web:<sha256>`).
- `src/pages.ts`: the Hebrew pages, including the `kk` bookmarklet. `tutorial()` is the one place that
  explains signing in: three steps for one device (iPhone Safari, Android Chrome, desktop), picked by the
  User-Agent on the sign-in page and by `?d=` on `/help`. `/pc` is the whole way to connect a watch from
  a computer. On Android, a link to kakas.org can open its home-screen app, where bookmarks don't
  run, so the steps say to type the address in Chrome. `/privacy` is the privacy policy that the store listing
  links to: update it whenever what the server or the watch stores changes. Its contact address is
  `CONTACT_EMAIL` in `wrangler.jsonc`.
- `src/tools.ts`: the MCP tools. Their queries copy the site's own (`x-acting-company` header and the
  company/course filters).
- `src/watch.ts`: pairing (`/watch/pair/start`, `/watch/pair/poll`, `/w`), `/watch/unpair`, and
  `/watch/summary` (`?lite=1` for the 15-minute background fetch: today only, no lists). A watch
  token maps to a user id; the session comes from that user's `Account`.
- `src/rollcall.ts`: `/watch/rollcall`, the only code that writes to the site, and only to the tables
  in `WRITABLE` (`supabase.ts`), for the user's own team. The rules copy the site's page: who may count,
  the first mark starts the count, an ended one is cleared after `auto_clear_minutes`. A count may
  arrive hours late or twice: marks older than a newer count on the site are dropped, and an ended
  count is logged once. A change the site refuses (RLS) is answered `{no: 1}`, and the watch drops it.
- `src/supabase.ts`: a small Supabase Auth and REST client.

### Sign-in

kakas.org allows only Google sign-in on its own domain, and we can't add our redirect URL to its
Supabase project. So a user brings their session over with the `kk` bookmarklet, run on kakas.org:
it takes the Supabase session from `localStorage`, removes it there (a session must have one
holder), and goes to `/link#t=<refresh token>`. The fragment never reaches the network as part
of the URL; `/link`'s script posts it. The server refreshes it into its own session, stores it in
the user's `Account`, sets the browser cookie, and redirects to the `__Host-kk-next` path: the
Claude `/authorize` request or the watch's `/w?pair=…`. A remembered browser skips all of this.

Android has its own way in, without the bookmark (`/paste` in `index.ts`): Google sign-in in another
tab, with PKCE, returning to a static image on kakas.org (its Supabase allows any path there), where
no script uses the code or clears the address. The person copies that address and pastes it here. The
verifier stays in the `__Host-kk-v` cookie, so a code signs in only the browser that started it: never
put the verifier, or anything else that would let a code work elsewhere, in a page or a URL.

- POST forms check `Origin`. Pages use `Referrer-Policy: same-origin`: with `no-referrer`,
  browsers post forms with `Origin: null`.
- Grants and watches from before accounts carried their own session; they move it to the
  `Account` on next use (`adopt(..., ifEmpty)`). Keep that path until old connections are gone.
- `GOOGLE_SIGN_IN = "on"` adds a direct Google button, which only works once the site lists our
  `/callback` URL.

Summary keys the watch reads (keep them short, since watch memory is small):
- `day`: `YYYY-MM-DD`.
- `upd`: `HH:MM`, Israel time.
- `ev` / `ev2`: today's and tomorrow's events, `[start, end, title, location, kind]`. `ev2` and the
  location are in the full summary only. With `next=1`, the lite `ev` is the next 12 events, without
  the ones already over: the watch keeps those in `evs` (`Store.keepPast`). Watches up to 1.0.1 don't
  send it, and get the day's first 12.
- The kind is one letter from the site's category (`kind()` in `watch.ts`, and in `Direct.mc`):
  `a` academy, `t` team, `c` company, `b` breaks, `m` meals and prayers, `l` ל"ע, `r` routine,
  `''` general. The watch colours events by it, and "skip breaks" skips `b` and `m`.
- `inq`: the unread inquiries count.
- `lt` / `ltl`: logistics tasks, a count and a list.
- `pl` / `pll`: polls, a count and a list.
- `fm` / `fml`: forms, a count and a list.
- `msg`: messages, `[title, body]`.
- `dt` / `dtl`: task deadlines (`task_deadline`) not marked done, from a week ago on: a count and
  a list `[DD.MM, title]`.
- `mb` / `mbl`: feedback forms (`mashov`) I have not finished, a count and a list (full summary
  only). "Finished" is the site's own `my_mashov_progress` function. Never fetch `mashov.items`:
  it is large and nested, and the watch could not parse it (error -400).

The deadlines and feedback are newer than the rest: if their queries fail, they are left out of the
summary instead of failing it.

Text is cleaned for the watch in `oneLine()`/`plain()`: HTML stripped, entities decoded, and links
shown as "(קישור)".

PostgREST checks column names before RLS. If a `select` names a column that a table doesn't have,
the whole summary fails (it returned 502 once: `team` exists only on `team_schedule`).

## Releases

`.github/workflows/`: `checks.yml` runs on every pull request, without secrets. `release.yml` runs on
every push to `main` and releases what is not live yet, with no further approval. Its secrets are in
the `release` environment, which only `main` can use. The design is in
`docs/superpowers/specs/2026-12-23-release-pipeline-design.md`.

- A new watch version is a higher `version` in `manifest.xml` plus `store/whats-new/<version>.md`.
  A change to the watch app without a new version is not released.
- The store's description, icon, banner and screenshots are the files in `garmin/store/` (see
  `listing.md` there), and are released when they change, with or without a new version. After a
  change to the screens, update `preview-screens.png` and run `garmin/tools/make_store_images.py`.
- Tags are the record of what is live: `server-live` and `store-live` (moved by each deploy and
  listing update) and `v<version>`.
  A version released by hand needs its tag added, or the workflow tries to release it again.
- `garmin/tools/publish-store.mjs` uploads to the store with the dashboard's own unofficial calls.
  It changes only the version, the description, What's New and the images. Its tests run against
  a made-up store:
  `node --test garmin/tools/publish-store.test.mjs`.
- The repository and its Actions logs are public: never print an answer from Garmin in full.

## Watch app

### Tools (Windows)

- Java 17+, e.g. Eclipse Temurin JRE.
- The Connect IQ SDK Manager (sign in with a Garmin account). Through it, install SDK 9.3.1 or newer
  and every device in `manifest.xml`.
- VS Code with the Monkey C extension is optional.
- A developer key, once and outside the repo:

```sh
openssl genrsa -out key.pem 4096
openssl pkcs8 -topk8 -inform PEM -outform DER -in key.pem -out %USERPROFILE%\.garmin\developer_key.der -nocrypt
```

### Build, run, install

```sh
cd garmin
monkeyc -f monkey.jungle -d fr965 -o bin/kakas.prg -y <key.der> -w
monkeyc -f monkey.jungle -d venu2 -o bin/kakas-venu2.prg -y <key.der> -w
monkeyc -f monkey.jungle -d vivoactive5 -o bin/kakas-vivoactive5.prg -y <key.der> -w
# and the same for each other id in manifest.xml
```

- Builds must pass the default type check with no warnings. The one exception: the Forerunner
  645 Music has no glances, so its build notes that the `(:glance)` annotations and the glance
  font's scope are ignored. `build-installer.ps1` lets exactly those through.
- Simulator: start `<sdk>/bin/simulator.exe`, then run `monkeydo bin/kakas.prg fr965`. Use the same
  `.prg` path and device id for the other watches.
- In the simulator, Ctrl+M shows memory use. The glance limit is 64 KB, and it currently uses about
  18 KB (23.5 of 28 on the 240 px watches).
- `System.println` from the app did not show in monkeydo's output, but the background service's does
  (redirect monkeydo's stdout to a file). Otherwise, draw on the screen.
- Install on a watch: connect it by USB and copy the `.prg` to `Internal Storage\GARMIN\Apps`. The
  watch shows up over MTP, not as a drive letter. It installs once unplugged.
- Installer for people without the SDK: `garmin/tools/build-installer.ps1` builds every watch into
  `garmin/dist/kakas-installer-<version>.zip` (git ignores `dist/`): `install.cmd` + `install.ps1`,
  `signin.cmd`, `server.txt` (`ServerUrl` from properties.xml), `kakas-<device>.prg` for each
  watch, and `README.txt` (Hebrew, from `tools/README-installer.txt`).
  `install.ps1` waits for the watch over MTP (or a `GARMIN\Apps` drive), picks the `.prg` by the name
  Windows shows ("Forerunner 965", "Venu 2", "vívoactive 5"; the accent is dropped before matching), and copies it as `kakas.prg`. A new device needs its
  entry in `$Models` there and a build in `build-installer.ps1`. Keep both scripts ASCII-only:
  Windows PowerShell 5.1 misreads other characters in a file without a byte-order mark.
- The installer signs the watch in too, before it waits for the watch. It does the watch's part of
  pairing (`/watch/pair/start`, opens the `/w?pair=` link in the PC's browser, polls
  `/watch/pair/poll`), then writes the token into the app's settings file,
  `GARMIN\Apps\SETTINGS\KAKAS.SET` (named after `kakas.prg`), as the hidden property `PairToken`.
  `Store.token()` falls back to it, and `Saved.takeInstalled()` moves it to Storage and clears it
  when the app opens (the background may not write settings). `Settings-Bytes` in `install.ps1`
  writes the `.SET` format; it matches the simulator's own file byte for byte. `-NoSignIn` skips
  it, `-SignInOnly` (`signin.cmd`) writes only the settings file, `-NoBrowser` prints the link.
  Unverified on a real watch: that it reads a `.SET` copied over USB. The simulator does
  (`%TEMP%\com.garmin.connectiq\GARMIN\APPS\SETTINGS`); it needs "Use Device HTTPS Requirements"
  off to reach a local `http` server.

### Store apps: beta and public

- Garmin tells a beta and a public app apart by the app ID, and a beta can't become public. The
  ID in `manifest.xml` is the beta's (and the cable installer's). The public app's ID is in
  `tools/build-store.ps1`: never change it. A watch treats the two as separate apps, each paired
  on its own.
- `tools/build-store.ps1` builds the beta's `.iq`; with `-Public`, the public app's. It writes
  `manifest-public.xml` and `monkey-public.jungle` from the normal ones (git ignores them), so the
  watch list and version stay in `manifest.xml`.
- `store/`: the listing's texts and form values (`listing.md`) and its images, with made-up data.
  Never put a real schedule in a store image. The Release workflow submits new versions of the
  public app; the beta and the listing's other fields are by hand, only when the owner asks.

### Two builds: server (default) and direct

- **Server** (`monkey.jungle`, the default, for everyone): data from the Kakas server, paired with a
  code. `mode/server/Mode.mc` sets `Mode.DIRECT = false`, and `mode/server/Direct.mc` is an empty
  stand-in, so the direct build's code is not in the build everyone installs.
- **Direct** (`-f "monkey.jungle;direct.jungle"`): the watch reads Supabase itself, with a login
  compiled in, and no server. For developers and testing. `node tools/direct.mjs --config <json
  with supabase_url, anon_key> --token-file <refresh token>` writes `mode/direct/Mode.mc`, which
  holds a login: it is gitignored, never commit it. The refresh token must be a session of its
  own (Supabase refresh tokens are single use). `mode/direct-src/Direct.mc` builds the same
  summary as `watch.ts` with the same queries and rules (sharedScope, array schedules, the
  personal-schedule rule, repeats dropped, `x-acting-company`), so the screens do not know which
  build they are in. Keep the two in step.
- `Direct.mc` is the one place a Supabase refresh happens outside the server's `Account`
  object. A lock in Storage (`rtLock`) keeps the background and the app from refreshing at the
  same time; a refused token is marked dead (`rtDead`) and never sent again, until a new build
  brings a new seed; a refresh with no answer is sent once more right away, inside Supabase's
  reuse window.
- `tools/direct.mjs --test-access <access token> --test-uid <id>`: a simulator test build with a
  short-lived access token and no refresh token, so no real login is used up. Its background
  fetch is the full one, so `System.println` in `Direct.finish()` shows every count in
  monkeydo's output (the background's prints do show there).

### Code map (`garmin/source`)

- `Roll.mc`: the team's roll call (ממ"יה), in the menu when the summary has `rc` or a list is saved.
  Counting never waits for the phone. In Storage: `rc` the server's last list, `rcq` the changes
  not sent yet (by person, with times), `rca` an answer the background got, for the app to take in.
  The app sends from `Roll.tick()`; closed, the background does (`RollSend.mc`), with a run every
  5 minutes while `rcq` waits. Not on the 240 px watches: their glance loads the background's code and
  a few hundred bytes more of it crashed the glance on a busy day. There it is sent when the app opens. What was sent is removed from `rcq` only if it did not change
  meanwhile. Pairing again keeps an unsent count if it is
  the same team (`unsure()`); disconnecting erases it. The list is fetched when its screen opens also with
  "refresh only by hand". The list keeps its order while open, so nobody moves from under the finger. The direct
  build has none.
- `KakasApp.mc`: the app, glance and background entry points. The background fetches a lite summary,
  then runs `Alerts`.
- `Alerts.mc` (background scope: the glance has no memory for the day's events): alerts before
  events and the morning brief, as `Background.requestApplicationWake` (the watch buzzes and offers to open the app). It also sets the
  next background run: just before the next alert, else in 15 minutes, never sooner than 5 minutes
  after the last run (the system throws otherwise). With alerts and the brief both off, it is the
  plain 15-minute `Duration` as before. How often to fetch is a setting (`sEvery`: 15, 30, 60 or
  180 minutes, 0 for only by hand; `Store.every()`). At 15 every run fetches; above it
  `untilFetch()` counts from the last saved fetch (`got`), and a run for an alert does not fetch. At
  0 nothing but `MainView.refresh()` fetches, not even opening the app, and with no alert left
  today no run is set. It reads the day's events from `evs`, not
  the full summary, and its text has no Hebrew, since the wake prompt is built-in UI. The settings
  (`sAlert`, `sSkip`, `sBrief`, `sEvery` in Storage) are in the menu's "הגדרות" (`HebMenu.prefs`).
- `Timeline.mc`: the day on an hour scale, from the menu's "ציר זמן": dark cards with a stripe in the
  kind's colour, side by side when events overlap. Short events make the whole scale taller, so
  that their name fits (`build()`). A card's text is wrapped once, when it is first drawn, and
  stays on the screen while the card's top scrolls off. It scrolls like `SectionView`. A tap opens
  an event in full; a swipe to the side changes the day (a new view, so the firmware slides it). The
  same swipe also comes as `onSwipe` or BACK, which `justTurned()` drops. Yesterday's data is
  shown with its date.
- `Saved.mc` (the app only): putting the full summary together, taking the installer's token.
  `keep()` takes a fetched summary and writes it to Storage only if it has news or what is there
  is 20 minutes old: writing is slow enough to feel in a scroll.
- `Store.mc` (glance and background scope): storage, the token, the summary, time helpers, and the
  texts they share (`nextLine`, `total`, `span`, `isOver`, `old`). `current()`
  picks the events to show first, for the glance, the home screen and the schedule alike: all that are
  on now (events can overlap), the first to end first; else the next, with any that start with it. With
  "skip breaks" on (`sSkip`), a break or a meal gives way to a real event.
  Every screen reads the day's events through `events()`, which leaves out prayers if the user hid
  them in the watch's menu (Storage `noPray`, off by default). The site has no field for them, so
  `isPrayer()` goes by the title, and keeps an event when in doubt.
  `Saved.summary()` and `events()` are kept in memory until `drop()`: reading Storage on every draw made
  scrolling slow. Whatever saves a summary must call `drop()`.
- `Glance.mc`: the name of the event on now (bold) and how long is left, with a bar; or the next one;
  or two at once (`two()` if both names fit, else the second as `+ name`). It redraws when the minute
  changes and when the background brings data. The right edge comes from the round screen's geometry and
  the glance's position on it, per device (in `right()`, taken from each device's `simulator.json`; the 240 px watches' in `GlanceSmall.mc`).
  A new device needs its numbers added there.
- `MainView.mc`: pairing (it sends the `/w?pair=` link to the phone with
  `Communications.openWebPage`; a tap or START sends it again), network calls (summary, pairing,
  unpairing), when to fetch (see Bluetooth below), the `Ui` module (colours, fonts, drawn icons, badges), and
  `HebMenu` (the menu: refresh, the home screen's style, the timeline, settings, disconnect).
- `HomeView.mc`: draws the home screen in one of five styles (`RING`, `LIST`, `DIAL`, `BLOCKS`,
  `CARDS`; Storage `style`), and says what is at a tap (`at()`). Laid out for 416 px. The default is
  `RING`, and `CARDS` on the rectangle and on the watches with few colours. Every style must show:
  one event on now, two at once, more ("+1"), the next one, two starting together, none, a long
  name, and a note in the clock's place.
- `ScheduleView.mc`: today's events as a `CustomMenu`, so the firmware scrolls and snaps it like
  the watch's own menus. An item's `dc` reaches the screen's right edge but not its left one.
  The Venu and vívoactive ignore the menu's `:focus` and open at the top, so there what is over
  goes to the end of the list. The menu redraws its items on every scroll step, so `EventItem`
  works out its lines once a minute (`layout()`) and `draw()` only draws them.
- `SectionView.mc`: cards in a scrolling column (one event in full, open items with count chips,
  messages that a tap opens in full). It follows the finger (`drag()`) and glides (`step()`).
- `Rtl.mc`: Hebrew line wrapping (read the next section first).

### Hebrew and right-to-left text

- The firmware runs the Unicode bidi algorithm, but always in a left-to-right paragraph. So
  `Rtl.mc` wraps lines in logical order and surrounds each Hebrew line with RLM (U+200F,
  zero-width).
- In a line that mixes in English (`לdrive`, `Google Drive`), `Rtl.line()` splits the line into
  Hebrew and English runs and emits them in reverse order.
- A no-break space (U+00A0) keeps two words on one line (`"עד" + nbsp + time`). `unglue()` draws it
  as a normal space, because the fonts have no glyph for it.
- The system font has no Hebrew. Never put Hebrew in `Menu2`, `Confirmation`, or other built-in UI.
  Use `HebMenu` (a `CustomMenu` drawn with our fonts) or draw it yourself.

### Fonts

The fonts are Heebo bitmap fonts (`resources/fonts/heb_{g,s,l,xl}`), made with
`tools/make_font.py`. The TTF is `Heebo[wght].ttf` from github.com/google/fonts (ofl/heebo), and it
is not in the repo. The glance font `heb_g` (28 px) is built with `full`, so English shows too, and so is
`heb_gb` (30 px, weight 700), the event's name there. Both
must stay glance-scoped (`scope="glance"` in `fonts.xml`).

`num` is digits and a colon only, for the ring style's big number (`make_font.py ... digits 700`).

The PNGs must be opaque, white on black: the resource compiler reads a pixel's brightness, not its
alpha. With white pixels and the shape in the alpha channel, `antialias="true"` did nothing and the
text was jagged. The ones in `resources-small/` are still like that, on purpose (not antialiased).
Shapes are smooth only after `Ui.smooth(dc)`, which every draw must call.

### Bluetooth: never wait for it

Requests go through the phone, which comes and goes. The screens always draw what is saved, and
`MainView.tick()` (every 3 seconds) does the rest: it drops a request with no answer after 40
seconds (`STUCK`), tries a failed one again after 15, 30, 60... seconds up to 5 minutes, fetches
again after 5 minutes (`FRESH`; longer if set, never in manual mode), and right away when the phone is back. No request is sent without
a phone (`Store.online()`), in the background either. A fetch the user did not ask for fails
quietly. `Ui.version` goes up only when a summary has news (`same()`), so an open message stays
open. A summary too large for the watch is asked for again with `lite=1`. To check: the
simulator's Settings > Connection Type > BLE, and a mock server that never answers.

### Pitfalls found so far

- **Events that end at midnight or later** ("22:00" to "00:00"): use `Store.end()` or `endOf()`,
  never `minutes(e[1])`, or they count as over all day. The server's `isOver()` has the same rule.
- **Timers:** some watches allow only three at once. `MainView`'s clock always runs, and redraws the
  other screens when the minute changes, so they need none of their own but for a glide.
- **Taps vs START:** a `BehaviorDelegate` sends a tap to `onSelect` before `onTap`. The delegates
  return `false` from `onSelect`, so taps reach `onTap` and START reaches `onKey(KEY_ENTER)`.
- **`System.getDeviceSettings()`** builds a large object: not in anything drawn often. `Ui.rect`,
  `Ui.width` and `Ui.height` have the screen's.
- **Watchdog:** the Venu 2 is slower, and building a screen can trip the watchdog ("Code Executed
  Too Long"). Keep per-character work small, and use `Rtl.split(..., max)` to stop once enough
  lines are wrapped.
- **Screen sizes:** lay things out for 454 px and scale by `screen / 454` (416 px: the Venu 2
  and FR 265; 390 px: the vívoactive 5 and 6, FR 70, 165, 170; 360 px: the Venu 2S and FR 265S).
  The Venu Sq 2 is a 320x360 rectangle: check `screenShape` wherever the round edge is kept
  clear (the home screen's `room()`, the section's card width, the glance's right edge).
- **The older Forerunners** (245 Music, 645 Music, 745, 945, 945 LTE: 240 px, Connect IQ 3.2
  and 3.3, hence `minApiLevel` 3.2.0):
  - Fonts: half-size ones in `resources-small/` (`monkey.jungle` adds it for them). Section
    sizes scale with the text font's height (`px()` in `SectionView`); anything new laid out in
    pixels should too.
  - Colours: 64 (each channel 00, 55, AA or FF), so dark greys turn black. The card colours are
    in `Palette.mc` in two versions, picked by `excludeAnnotations` in `monkey.jungle`.
  - The 645 Music has no glances: it is an old-style widget, which opens on the home screen.
  - Memory: the glance and the background have 32 KB and 64 KB. Neither loads the full summary:
    the background saves its lite one as `lite`, both saves write the glance's small copy `gl`,
    and `Saved.summary()` merges `lite` into `sum` for the app.
    `evs` is the whole day's events, for the app and `Alerts`; `gl` has only the
    next 6 (10 on the other watches), trimmed: the 745's glance has about 4 KB left for data. A
    run that does not fetch renews it from `evs` (`Alerts.renewGlance()`).
  - No touchscreen: START opens a cut message (`SectionView.press()`).
  - The 245 and 55 have only 64 KB for the whole app: the code and fonts alone take 54 KB, so
    they are not supported yet. The Forerunner 45 runs no apps.
  Fonts don't scale: size anything that holds text from the text (`Ui.badge` grows to fit).
  Keep text inside the round edge; the usable width at a given height is
  `2 * sqrt(r^2 - dy^2)`.
- **Launcher icons:** the 965 wants 65x65 (`resources/`), the Venu 2 70x70
  (`resources-venu2/`), the vívoactive 5 56x56 (`resources-vivoactive5/`). The others share
  `resources-icon<size>/` (40, 54, 60, 61), each listed in `monkey.jungle`. The size is `launcherIcon` in the
  device's `compiler.json`.
  All are made from `tools/logo.png` with `tools/make_icon.py`, on a circle: round screens cut a
  square's corners off in the glance list, and the Venu draws a ring around it.
- **Glance memory:** glance code and resources need `(:glance)` or `scope="glance"`. On the 240 px
  watches a busy day ran out of it, so `Store.glanceOf()` keeps six events at most there, none that is
  over, with short names, and they have a small glance of their own (`GlanceSmall.mc`, `(:fewcolor)`). The
  background's code (`Alerts`, `KakasService`) counts too: these watches load it with the glance. Test changes there with
  16 events and long names, in a release build (`-r`), as the store and the installer have: a
  debug build takes 2 KB more and runs out of memory on such a day. On the 745 it then uses 26.1 KB of 28.6. Several simulators at once sometimes stop repainting their window: look
  for the draws in the log, not only at the picture.

### Adding a device

1. Add it to `manifest.xml`, and its icon: a `resources-icon<size>/` line in `monkey.jungle`
   (make the folder if no device has that size yet).
2. Add its glance position in `Glance.right()`. Two devices with the same screen size are told
   apart by the glance's width (the vívoactive 5 and 6; the FR 165 and the FR 70/170).
3. Build with no warnings, then check the glance, home screen, sections and pairing in the
   simulator.
4. Add it to the installer: its name pattern and file in `$Models` in `tools/install.ps1`, and its
   id in the build loop of `tools/build-installer.ps1`.
