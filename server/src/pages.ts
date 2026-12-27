// The server's web pages (Hebrew, right to left): signing in, the bookmark that brings the
// kakas.org session over, connecting Claude, pairing a watch, and the account page.
import type { ConsentDescription } from '@cloudflare/workers-oauth-provider';
import type { Browser } from './account';

export const escape = (v: string) => v.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

export function page(title: string, body: string, status = 200, headers = new Headers()): Response {
  headers.set('Content-Type', 'text/html; charset=utf-8');
  headers.set('Cache-Control', 'no-store');
  headers.set('Content-Security-Policy', "frame-ancestors 'none'");
  headers.set('X-Frame-Options', 'DENY');
  headers.set('Referrer-Policy', 'same-origin'); // 'no-referrer' would post forms with Origin: null
  return new Response(
    `<!doctype html><html lang="he" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${escape(title)}</title><style>
body{font:16px/1.5 system-ui,-apple-system,sans-serif;max-width:30rem;margin:2.5rem auto;padding:0 1.25rem;color:#1b1f27;background:#f7f9fb}
h1{font-size:1.35rem;color:#173964}h2{font-size:1.05rem;color:#173964;margin-top:1.4rem}.card{background:#fff;border:1px solid #dde3ea;border-radius:14px;padding:1.25rem 1.5rem}
ul,ol{padding-inline-start:1.3rem}li{margin:.25rem 0}button,.btn{font:inherit;padding:.65rem 1.2rem;border-radius:10px;border:1px solid #173964;cursor:pointer;text-decoration:none;display:inline-block}
.go{background:#173964;color:#fff}.no{background:#fff;color:#173964}.muted{color:#5b6573;font-size:.9rem}.warn{color:#9a3412}.err{color:#b91c1c;font-weight:600}.ok{color:#15803d}
textarea{width:100%;box-sizing:border-box;font:14px/1.4 ui-monospace,monospace;padding:.6rem;border:1px solid #c7d0db;border-radius:10px;direction:ltr}
input.code{font:inherit;font-size:1.4rem;width:100%;box-sizing:border-box;padding:.5rem;border:1px solid #c7d0db;border-radius:10px;direction:ltr;text-align:center}
code{background:#eef2f6;padding:.1rem .3rem;border-radius:5px}.bm{background:#173964;color:#fff;padding:.4rem 1rem;border-radius:999px;text-decoration:none;font-weight:600}
.step{display:flex;gap:.8rem;margin:1.3rem 0}.step>b{flex:none;width:1.8rem;height:1.8rem;line-height:1.8rem;text-align:center;border-radius:50%;background:#173964;color:#fff}
.step>div{flex:1;min-width:0}.step h2{margin:.1rem 0 .3rem}.step p{margin:.4rem 0}.step ol{margin:.4rem 0}.pick a,.pick strong{margin-inline-end:.8rem}
details{margin-top:.8rem}summary{cursor:pointer;color:#173964}
</style></head><body><div class="card">${body}</div></body></html>`,
    { status, headers }
  );
}

const nameOf = (who: Browser) => (who.name ? escape(who.name) : 'החשבון שלך');

/**
 * The bookmark: run on kakas.org, it takes the site's session from this browser and brings
 * it to the server, in the address's #fragment, which is never sent over the network as part
 * of the address. The site in this browser is signed out, since a session must have one user.
 */
export function bookmarklet(origin: string): string {
  const js = `(()=>{if(!/(^|\\.)kakas\\.org$/.test(location.hostname)){alert('יש להפעיל את הסימנייה בתוך האתר kakas.org');return}
const k=Object.keys(localStorage).find(x=>/^sb-.+-auth-token$/.test(x));
const s=k&&JSON.parse(localStorage.getItem(k));const t=s&&(s.currentSession||s).refresh_token;
if(!t){alert('לא נמצאה התחברות. מתחברים לקקסיה ומפעילים את הסימנייה שוב.');return}
if(!confirm('לחבר את הקקסיה לשעון ול-Claude? הדפדפן הזה יתנתק מהאתר, ואפשר להתחבר אליו מחדש מיד.'))return;
localStorage.removeItem(k);location.href=${JSON.stringify(origin)}+'/link#t='+encodeURIComponent(t)})()`;
  return 'javascript:' + js.replace(/\n/g, '');
}

/** What the person is reading this on: each has its own way to save and run the bookmark. */
export type Device = 'iphone' | 'android' | 'pc';
export function deviceOf(userAgent: string | null): Device {
  const ua = userAgent ?? '';
  return /iPhone|iPad|iPod/.test(ua) ? 'iphone' : /Android/.test(ua) ? 'android' : 'pc';
}

const step = (n: number, title: string, body: string) => `<div class="step"><b>${n}</b><div><h2>${title}</h2>${body}</div></div>`;

/** Copies the bookmark's text; if the browser refuses, shows it to copy by hand. Once per page. */
const copyButton = (bm: string) => `<button class="go" type="button" onclick="var b=this,t=document.getElementById('bm');navigator.clipboard.writeText(t.value).then(()=>b.textContent='הועתק ✓',()=>{t.hidden=false;t.focus();t.select()})">העתקת הסימנייה</button>
<textarea id="bm" rows="3" readonly hidden onclick="this.select()">${bm}</textarea>`;

/** An iPad calls itself a Mac, but has a touchscreen: show it the iPhone's steps. Not while /link holds a session. */
const iPadCheck = `<script>if(/Macintosh/.test(navigator.userAgent)&&navigator.maxTouchPoints>1&&!location.hash)location.replace('/help?d=iphone')</script>`;

const ONCE = '<p class="muted">פעם אחת בלבד. כבר שמרת? עוברים לשלב 2.</p>';
const SAVE = 'שומרים סימנייה בשם kk';
const RUN = 'מפעילים את kk';
const APPROVE = 'מאשרים, והדפדפן חוזר לכאן לבד.';

/** The three steps, for one device: the bookmark, or on Android copying an address (/paste). */
function tutorial(device: Device, origin: string): string {
  const bm = escape(bookmarklet(origin));
  if (device === 'iphone') {
    return (
      step(1, SAVE, `${ONCE}<ol><li>${copyButton(bm)}</li>
<li>כאן ב-Safari: כפתור השיתוף ← <strong>הוספת סימנייה</strong> ← בשם כותבים <code>kk</code> ← שמירה.</li>
<li>כפתור הסימניות (הספר) ← <strong>עריכה</strong> ← <code>kk</code> ← מוחקים את הכתובת ומדביקים במקומה ← סיום.</li></ol>`) +
      step(2, 'נכנסים ל-kakas.org', `<p>פותחים ב-Safari את <a href="https://kakas.org/">kakas.org</a> ומתחברים. לא מהאפליקציה שעל מסך הבית.</p>`) +
      step(3, RUN, `<p>בתוך האתר: כפתור הסימניות (הספר) ← <code>kk</code>. ${APPROVE}</p>`)
    );
  }
  if (device === 'android') {
    return (
      step(1, 'מתחברים עם Google', `<p>עם החשבון של kakas.org. נפתחת לשונית חדשה.</p>
<p><a class="btn go" href="/paste/go" target="_blank" rel="noopener">התחברות עם Google</a></p>`) +
      step(2, 'מעתיקים את הכתובת', `<p>בסוף מופיע הסמל של הקקסיה. נוגעים בשורת הכתובת למעלה, ואז בסמל ההעתקה.</p>`) +
      step(3, 'חוזרים לכאן ומדביקים', `<form method="post" action="/paste"><p><textarea name="u" rows="2" required autocomplete="off" spellcheck="false" aria-label="הכתובת שהעתקת" placeholder="https://kakas.org/…"></textarea></p>
<p><button class="go">סיום ההתחברות</button></p></form>
<p class="muted">יש 5 דקות מההתחברות. הכתובת היא כמו סיסמה: מדביקים אותה רק כאן, ולא שולחים לאף אחד.</p>`)
    );
  }
  return (
    step(1, SAVE, `${ONCE}<ol><li>מציגים את סרגל הסימניות: <strong>Ctrl+Shift+B</strong>, וב-Mac <bdi dir="ltr"><strong>⌘+Shift+B</strong></bdi>.</li>
<li>גוררים לסרגל את הכפתור הזה: <a class="bm" href="${bm}" onclick="alert('גוררים אותי לסרגל הסימניות, ומפעילים אותי בתוך kakas.org');return false">kk</a></li></ol>
<details><summary>הגרירה לא עובדת?</summary><p>${copyButton(bm)}</p>
<p>לחיצה ימנית על סרגל הסימניות ← <strong>הוספת דף</strong> ← בשם כותבים <code>kk</code>, ובכתובת מדביקים ← שמירה.</p></details>`) +
    step(2, 'נכנסים ל-kakas.org', `<p>פותחים את <a href="https://kakas.org/" target="_blank" rel="noopener">kakas.org</a> באותו דפדפן ומתחברים.</p>`) +
    step(3, RUN, `<p>בתוך האתר, לוחצים על <code>kk</code> בסרגל הסימניות. ${APPROVE}</p>`)
  );
}

/** The bookmark on Android: a second way, since it has not worked for everyone there. */
function androidBookmark(origin: string): string {
  const bm = escape(bookmarklet(origin));
  // A link to kakas.org opens its home-screen app where that is installed, and bookmarks do not
  // run there; an address typed in Chrome stays in Chrome.
  return (
    step(1, SAVE, `${ONCE}<ol><li>${copyButton(bm)}</li>
<li>כאן ב-Chrome: תפריט ⋮ ← הכוכב&nbsp;☆.</li>
<li>תפריט ⋮ ← <strong>סימניות</strong> ← ⋮ ליד הסימנייה החדשה ← <strong>עריכה</strong>. בשם כותבים <code>kk</code>, ובכתובת מוחקים הכול ומדביקים ← חזרה.</li></ol>`) +
    step(2, 'נכנסים ל-kakas.org', `<p>כותבים <code>kakas.org</code> בשורת הכתובת של Chrome ומתחברים. לא מהאפליקציה שעל מסך הבית: שם הסימנייה לא עובדת.</p>`) +
    step(3, RUN, `<p>בתוך האתר: נוגעים בשורת הכתובת, כותבים <code>kk</code>, ובוחרים את השורה עם הכוכב ☆ (לא את החיפוש). ${APPROVE}</p>
<p class="muted">לא קרה כלום? כשהאתר פתוח: תפריט ⋮ ← סימניות ← <code>kk</code>. זה עובד ב-Chrome מעודכן.</p>`)
  );
}

/** Below the steps: the other devices, the way out for a phone, and what the bookmark does. */
function tutorialNotes(device: Device, origin: string): string {
  const host = escape(new URL(origin).host);
  const names: [Device, string][] = [['iphone', 'iPhone'], ['android', 'Android'], ['pc', 'מחשב']];
  const pick = names.map(([d, name]) => (d === device ? `<strong>${name}</strong>` : `<a href="/help?d=${d}">${name}</a>`)).join('');
  const stored = '<a href="/privacy">מה נשמר, ואיך מוחקים</a>.';
  const bookmark = `<details><summary>מה הסימנייה עושה?</summary>
<p>היא מעבירה את ההתחברות שלך מ-kakas.org לשרת הזה, שמציג את המידע ולא משנה דבר באתר, חוץ מספירת ממ"יה שעושים בשעון. לכן האתר מתנתק בדפדפן הזה${device === 'android' ? ' (וגם באפליקציה שעל מסך הבית)' : ''}, ומתחברים אליו מחדש כרגיל. ${stored}</p>
<p class="warn">כמו כל התחברות, היא נותנת גישה לחשבון. מפעילים אותה רק כשהיא שולחת לשרת הזה (<bdi>${host}</bdi>).</p></details>`;
  return `${device === 'pc' ? '' : `<p><strong>לא מסתדר בטלפון?</strong> ${device === 'android' ? 'למשל, נפתחה האפליקציה של הקקסיה ואין שורת כתובת. ' : ''}מחברים את השעון מהמחשב. פותחים שם ב-Chrome את <a href="/pc"><bdi>${host}/pc</bdi></a></p>`}
<p class="muted pick">ההוראות ל: ${pick}</p>
${device === 'android' ? `<details><summary>מה קורה כאן?</summary>
<p>Google מחזיר לאתר הקקסיה כתובת עם קוד חד-פעמי. השרת הזה מחליף אותו בהתחברות משלו, ומשתמש בה כדי להציג את המידע. הוא לא משנה דבר באתר, חוץ מספירת ממ"יה שעושים בשעון. הקוד עובד רק בדפדפן שבו התחלת, והאתר לא מתנתק. ${stored}</p></details>
<details><summary>דרך אחרת: עם סימנייה</summary>${androidBookmark(origin)}${bookmark}</details>` : bookmark}`;
}

/** Signing in: from kakas.org, with the device's steps. `purpose` says what it is for. */
export function signInPage(purpose: string, opts: { device: Device; origin: string; error?: string; google?: boolean }): string {
  return `${opts.device === 'pc' ? iPadCheck : ''}<h1>התחברות לקקסיה</h1>
${opts.error ? `<p class="err">${escape(opts.error)}</p>` : ''}
<p>${escape(purpose)} מתחברים פעם אחת בדפדפן הזה, והוא יזכור.</p>
${opts.google ? '<p><a class="btn go" href="/signin/google">התחברות עם Google</a></p><p>או בדרך אחרת:</p>' : ''}
${tutorial(opts.device, opts.origin)}
${tutorialNotes(opts.device, opts.origin)}`;
}

/** /link: the bookmark lands here with the session in #t=; post it, out of the address bar. */
export function linkPage(signIn: string): string {
  return `<div id="in">${signIn}</div>
<form id="f" method="post" action="/link" hidden><input type="hidden" name="t" id="t"></form>
<script>(function(){var m=location.hash.match(/^#t=([^&]+)/);if(!m)return;history.replaceState(null,'',location.pathname);
document.getElementById('in').innerHTML='<h1>מתחברים…</h1>';document.getElementById('t').value=decodeURIComponent(m[1]);document.getElementById('f').submit()})()</script>`;
}

/** /help: the same steps, for any device (?d=). */
export function helpPage(origin: string, device: Device, picked = false): string {
  return `${device === 'pc' && !picked ? iPadCheck : ''}<h1>איך מתחברים</h1>
<p>שלושה שלבים, כמה דקות. אחר כך הדפדפן זוכר, וכל חיבור נוסף הוא בלחיצה.</p>
${tutorial(device, origin)}
${tutorialNotes(device, origin)}`;
}

/** /pc: connecting a watch from a computer, start to end, for whoever the phone does not work for. */
export function pcPage(origin: string, who: Browser | null): string {
  const code = (n: number) => step(n, 'מקלידים את הקוד מהשעון', `<p>פותחים את Kakas בשעון. מופיע קוד בן 8 ספרות: מקלידים אותו ${who ? '' : 'בדף שנפתח אחרי האישור, או '}<a href="/w">כאן</a>, ולוחצים <strong>חיבור השעון</strong>.</p>
<p class="muted">הקוד טוב ל-10 דקות, ואחר כך השעון מציג חדש. מהקישור שמגיע לטלפון אפשר להתעלם.</p>`);
  return `<h1>חיבור השעון מהמחשב</h1>
<p>ב-Chrome או Edge. בטלפון לא עושים כלום, רק ש-Garmin Connect יהיה מחובר לשעון.</p>
${who ? `<p class="ok">הדפדפן הזה כבר מחובר (${nameOf(who)}) ✓ נשאר רק הקוד.</p>${code(1)}` : tutorial('pc', origin) + code(4)}
<p class="muted">מחשב משותף? בסוף לוחצים "התנתקות בדפדפן הזה" ב<a href="/">דף החשבון</a>. השעון נשאר מחובר.</p>
${who ? '' : tutorialNotes('pc', origin)}`;
}

export function consentPage(d: ConsentDescription, handle: string, who: Browser, switchUrl: string): string {
  const client = d.clientDomain
    ? `<strong>${escape(d.clientName)}</strong> (${escape(d.clientDomain)})`
    : `<strong>${escape(d.clientName)}</strong> <span class="muted">(שם שהאפליקציה מסרה בעצמה)</span>`;
  return `<h1>חיבור הקקסיה ל-Claude</h1>
<p>${client} מבקש גישת <strong>קריאה בלבד</strong> לקקסיה של <strong>${nameOf(who)}</strong>:</p>
<ul><li>לו"ז</li><li>משימות לוגיסטיקה</li><li>פניות</li><li>טפסים וסקרים</li><li>קישורים והודעות</li></ul>
<p class="muted">הגישה תישלח אל <strong>${escape(d.redirectHost)}</strong>.</p>
${d.redirectIsLoopback ? '<p class="warn">הגישה נשלחת לאפליקציה על המחשב הזה. ממשיכים רק אם התחלת את החיבור עכשיו.</p>' : ''}
<form method="post"><input type="hidden" name="handle" value="${escape(handle)}">
<p><button class="go" name="decision" value="approve">אישור וחיבור</button> <button class="no" name="decision" value="deny">ביטול</button></p></form>
<p class="muted">לא החשבון הנכון? <a href="${escape(switchUrl)}">התחברות עם חשבון אחר</a></p>`;
}

export function watchPage(who: Browser, pair: string, switchUrl: string, error?: string): string {
  return `<h1>חיבור שעון Garmin</h1>
${error ? `<p class="err">${escape(error)}</p>` : ''}
<form method="post">
<p>השעון יציג את הקקסיה של <strong>${nameOf(who)}</strong>.</p>
<p><label for="pair">הקוד שמוצג בשעון</label></p>
<p><input class="code" id="pair" name="pair" value="${escape(pair)}" inputmode="numeric" autocomplete="one-time-code" placeholder="1234-5678"></p>
<p><button class="go">חיבור השעון</button></p></form>
<p class="muted">לא החשבון הנכון? <a href="${escape(switchUrl)}">התחברות עם חשבון אחר</a></p>`;
}

export const watchDone = `<h1>השעון חובר <span class="ok">✓</span></h1><p>תוך כמה שניות השעון יציג את הנתונים מהקקסיה.</p>
<p class="muted">כדי לנתק: בשעון, בתפריט של האפליקציה (לחיצה ארוכה על UP), "ניתוק".</p>`;

export function accountPage(origin: string, who: Browser, done?: string): string {
  return `<h1>הקקסיה בשעון וב-Claude</h1>
${done ? `<p class="ok">${escape(done)}</p>` : ''}
<p>מחובר: <strong>${nameOf(who)}</strong>. השעונים ו-Claude משתמשים בהתחברות הזו.</p>
<h2>חיבור</h2>
<ul><li><strong>שעון</strong>: פותחים את האפליקציה בשעון. הקישור מגיע לטלפון (או: <a href="/w">הקלדת הקוד מהשעון</a>).</li>
<li><strong>Claude</strong>: בהגדרות ← Connectors ← הוספת connector מותאם, בכתובת <code>${escape(origin)}/mcp</code>.</li></ul>
<h2>ניתוק</h2>
<form method="post">
<p><button class="no" name="do" value="browser">התנתקות בדפדפן הזה</button></p>
<p><button class="no" name="do" value="all" onclick="return confirm('לנתק את השעונים ואת Claude? כדי לחבר שוב צריך להתחבר מחדש.')">ניתוק הכול: שעונים ו-Claude</button></p></form>`;
}

export function homePage(origin: string): string {
  return `<h1>הקקסיה בשעון וב-Claude</h1>
<p>השרת הזה מציג את הקקסיה בשעון Garmin וב-Claude. ב-Claude לקריאה בלבד. מהשעון אפשר גם לספור את הצוות (ממ"יה), והספירה נשמרת באתר.</p>
<ul><li><a href="/signin?next=%2F">התחברות</a> (פעם אחת בכל דפדפן)</li>
<li><a href="/pc">חיבור שעון מהמחשב</a></li>
<li><a href="/w">חיבור שעון בהקלדת קוד</a></li>
<li><a href="/help">איך מתחברים</a></li>
<li><a href="/privacy">פרטיות</a></li></ul>
<p class="muted">כתובת ה-connector ל-Claude: <code>${escape(origin)}/mcp</code></p>`;
}

/** /privacy: what the server keeps. The app store asks for it; keep it true when that changes. */
export function privacyPage(contact?: string): string {
  const mail = contact && `<a href="mailto:${escape(contact)}">${escape(contact)}</a>`;
  return `<h1>פרטיות</h1>
<p>Kakas מציג את המידע שלך מ-kakas.org בשעון Garmin, ואם בחרת בכך גם ב-Claude. הוא לא משנה דבר באתר, חוץ מדבר אחד: מי שמורשה לספור את הצוות שלו (ממ"יה) יכול לעשות זאת בשעון, והספירה נשמרת באתר. זה פרויקט עצמאי וחינמי, בלי פרסומות ובלי כלי מעקב. עודכן: 27.12.2026.</p>
<h2>מה השרת שומר</h2>
<ul><li>השם, כתובת האימייל ומזהה המשתמש שלך ב-kakas.org.</li>
<li>ההתחברות שלך ל-kakas.org (טוקנים, לא סיסמה). היא נותנת גישה לחשבון, והשרת משתמש בה רק כדי לקרוא, וכדי לשמור באתר ספירת ממ"יה שעשית בשעון.</li>
<li>רשומות של השעונים, הדפדפנים וחיבורי Claude שחיברת, ועוגיות שזוכרות את הדפדפן.</li></ul>
<h2>מה השרת לא שומר</h2>
<p>הלו"ז, המשימות, הפניות, הסקרים, הטפסים, ההודעות ורשימת הממ"יה נקראים מ-kakas.org בכל בקשה, עוברים דרך השרת ולא נשמרים בו.</p>
<h2>מה השעון שומר</h2>
<p>את הסיכום האחרון, טוקן חיבור וההגדרות. למי שמורשה לספור את הצוות: גם את רשימת הצוות שלו, עם מי נוכח וסיבות ההיעדרות, כדי שאפשר יהיה לספור בלי טלפון. האפליקציה לא קוראת נתוני בריאות, כושר או מיקום. "ניתוק" בתפריט מוחק מהשעון את החיבור.</p>
<h2>למי המידע עובר</h2>
<ul><li>לשעון, דרך אפליקציית Garmin Connect בטלפון.</li>
<li>ל-Claude (Anthropic), רק אם חיברת אותו, ורק מה ש-Claude מבקש.</li>
<li>השרת פועל אצל Cloudflare, ששומרת לזמן קצר יומנים טכניים של בקשות (למשל שעה, כתובת הדף ושגיאות). ייתכן שהעיבוד נעשה מחוץ לישראל.</li></ul>
<p>המידע לא נמכר, ולא נמסר לאף אחד אחר.</p>
<h2>מחיקה</h2>
<p>ב<a href="/">דף החשבון</a>, "ניתוק הכול" מוחק מהשרת את ההתחברות, את השם ואת האימייל, ומנתק את השעונים ואת Claude. עשויות להישאר רשומות טכניות של חיבורים ישנים (מזהה המשתמש, ובחיבור ל-Claude גם השם), שלא נותנות גישה למידע.${mail ? ' אפשר לבקש למחוק גם אותן.' : ''}</p>
${mail ? `<h2>יצירת קשר</h2><p>לשאלות, לעיון במידע ולמחיקה: ${mail}</p>` : ''}
<div lang="en" dir="ltr"><h2>In English</h2>
<p>Kakas shows your own kakas.org data on a Garmin watch and, if you connect it, in Claude. It is free and has no ads or tracking. It changes nothing on the site, with one exception: people who may take their team's roll call can do it on the watch, and it is saved on the site.</p>
<ul><li><strong>Kept on the server:</strong> your kakas.org name, email and user ID, your kakas.org session (tokens, never a password), records of the watches, browsers and Claude connections you linked, and cookies that remember your browser.</li>
<li><strong>Not kept on the server:</strong> your schedule, tasks, inquiries, polls, forms, messages and your team's roll call. They are read on each request and passed on.</li>
<li><strong>Kept on the watch:</strong> the latest summary, a pairing token and the settings. For people who may take their team's roll call, also the team's names, who is present and the reasons for absence, so that it works without the phone. The app reads no health, fitness or location data.</li>
<li><strong>Who receives data:</strong> your watch, through Garmin Connect; Anthropic, only if you connect Claude; and Cloudflare, which hosts the server and keeps short-lived technical logs. Nothing is sold or given to anyone else.</li>
<li><strong>Deleting it:</strong> "ניתוק הכול" (disconnect everything) on the <a href="/">account page</a> deletes your session, name and email. Technical records of old connections may remain (your user ID, and for Claude also your name); they give no access to data.${mail ? ` To have them deleted too, or for any question, write to ${mail}.` : ''}</li></ul></div>`;
}

export function errorPage(msg: string): string {
  return `<h1>משהו השתבש</h1><p>${escape(msg)}</p><p class="muted">אפשר לנסות שוב.</p>`;
}
