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

const howToRun = `<ul>
<li><strong>iPhone</strong> (Safari): כפתור הסימניות (הספר) ← <code>kk</code>.</li>
<li><strong>Android</strong> (Chrome): נוגעים בשורת הכתובת, כותבים <code>kk</code>, ובוחרים מההצעות את הסימנייה (עם הכוכב). מתפריט הסימניות היא לא תעבוד.</li>
<li><strong>מחשב</strong>: לוחצים על <code>kk</code> בסרגל הסימניות.</li></ul>`;

/** Signing in: from kakas.org, with the bookmark. `purpose` says what it is for. */
export function signInPage(purpose: string, opts: { error?: string; google?: boolean } = {}): string {
  return `<h1>התחברות לקקסיה</h1>
${opts.error ? `<p class="err">${escape(opts.error)}</p>` : ''}
<p>${escape(purpose)} צריך להתחבר פעם אחת בדפדפן הזה. אחר כך הוא נזכר, ומחברים שעונים ואת Claude בלחיצה.</p>
<ol><li><a href="https://kakas.org/">פותחים את kakas.org</a> כאן, בדפדפן הזה, ומתחברים אליו אם צריך.</li>
<li>מפעילים את הסימנייה <code>kk</code>:${howToRun}</li>
<li>מאשרים, וחוזרים לכאן לבד.</li></ol>
<p><strong>עוד אין לך את הסימנייה?</strong> <a href="/help">ככה שומרים אותה</a> (פעם אחת, כדקה).</p>
${opts.google ? '<p><a class="btn no" href="/signin/google">או: התחברות עם Google</a></p>' : ''}
<p class="muted">הסימנייה מעבירה את ההתחברות מהאתר לשרת הזה, ולכן האתר בדפדפן הזה מתנתק. מתחברים אליו מחדש כרגיל. <a href="/privacy">מה נשמר, ואיך מוחקים</a>.</p>`;
}

/** /link: the bookmark lands here with the session in #t=; post it, out of the address bar. */
export function linkPage(signIn: string): string {
  return `<div id="in">${signIn}</div>
<form id="f" method="post" action="/link" hidden><input type="hidden" name="t" id="t"></form>
<script>(function(){var m=location.hash.match(/^#t=([^&]+)/);if(!m)return;history.replaceState(null,'',location.pathname);
document.getElementById('in').innerHTML='<h1>מתחברים…</h1>';document.getElementById('t').value=decodeURIComponent(m[1]);document.getElementById('f').submit()})()</script>`;
}

export function helpPage(origin: string): string {
  const bm = escape(bookmarklet(origin));
  return `<h1>הסימנייה <code>kk</code></h1>
<p>הסימנייה מחברת את הקקסיה לשעון ול-Claude. שומרים אותה פעם אחת, בדפדפן שבו נכנסים ל-kakas.org.</p>
<p><button class="go" type="button" onclick="navigator.clipboard.writeText(document.getElementById('bm').value).then(()=>this.textContent='הועתק ✓',()=>{var t=document.getElementById('bm');t.focus();t.select()})">העתקת הטקסט של הסימנייה</button></p>
<textarea id="bm" rows="3" readonly onclick="this.select()">${bm}</textarea>

<h2>iPhone (Safari)</h2>
<ol><li>לוחצים למעלה על <strong>העתקת הטקסט</strong>.</li>
<li>בדף הזה: כפתור השיתוף ← <strong>הוספת סימנייה</strong> ← שם: <code>kk</code> ← שמירה.</li>
<li>כפתור הסימניות (הספר) ← <strong>עריכה</strong> ← <code>kk</code> ← מוחקים את הכתובת, מדביקים במקומה את הטקסט ← סיום.</li></ol>
<p class="muted">אם נכנסים לקקסיה מהאפליקציה שעל מסך הבית: את הסימנייה מפעילים ב-Safari, אז צריך להתחבר לאתר גם ב-Safari (פעם אחת). האפליקציה שעל מסך הבית נשארת מחוברת.</p>

<h2>Android (Chrome)</h2>
<ol><li>לוחצים למעלה על <strong>העתקת הטקסט</strong>.</li>
<li>בדף הזה: תפריט ⋮ ← הכוכב (☆), לשמירת סימנייה.</li>
<li>תפריט ⋮ ← <strong>סימניות</strong> ← ⋮ ליד הסימנייה החדשה ← <strong>עריכה</strong> ← שם: <code>kk</code>, ובכתובת: מוחקים ומדביקים את הטקסט ← חזרה.</li></ol>
<p class="muted">ב-Chrome ל-Android מפעילים את הסימנייה משורת הכתובת: כותבים <code>kk</code> ובוחרים אותה מההצעות. אם נכנסים לקקסיה מאפליקציה שעל מסך הבית, גם היא תתנתק (היא חולקת את ההתחברות עם Chrome). מתחברים מחדש כרגיל.</p>

<h2>מחשב</h2>
<p>גוררים את הכפתור הזה אל סרגל הסימניות (Ctrl+Shift+B מציג אותו): <a class="bm" href="${bm}" onclick="alert('גוררים אותי לסרגל הסימניות, ומפעילים אותי בתוך kakas.org');return false">kk</a></p>

<h2>הפעלה</h2>
<ol><li>נכנסים ל-<a href="https://kakas.org/">kakas.org</a> ומתחברים.</li>
<li>מפעילים את <code>kk</code>:${howToRun}</li>
<li>מאשרים. הדפדפן עובר לכאן, וההתחברות נשמרת.</li></ol>
<p class="muted">הדפדפן הזה מתנתק מהאתר, וזה בכוונה: ההתחברות עוברת לשרת, וכל התחברות שייכת למקום אחד. מתחברים לאתר מחדש כרגיל, וזו התחברות נפרדת.</p>
<p class="warn">כמו כל התחברות, הסימנייה מוסרת גישה לחשבון: מפעילים אותה רק כשהיא שולחת לשרת הזה (${escape(new URL(origin).host)}).</p>`;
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
<p><button class="no" name="do" value="all" onclick="return confirm('לנתק את השעונים ואת Claude? כדי לחבר שוב צריך להתחבר מחדש עם הסימנייה.')">ניתוק הכול: שעונים ו-Claude</button></p></form>`;
}

export function homePage(origin: string): string {
  return `<h1>הקקסיה בשעון וב-Claude</h1>
<p>השרת הזה מציג את הקקסיה, לקריאה בלבד, בשעון Garmin וב-Claude.</p>
<ul><li><a href="/signin?next=%2F">התחברות</a> (פעם אחת בכל דפדפן)</li>
<li><a href="/help">הסימנייה <code>kk</code>: שמירה והפעלה</a></li>
<li><a href="/w">חיבור שעון בהקלדת קוד</a></li>
<li><a href="/privacy">פרטיות</a></li></ul>
<p class="muted">כתובת ה-connector ל-Claude: <code>${escape(origin)}/mcp</code></p>`;
}

/** /privacy: what the server keeps. The app store asks for it; keep it true when that changes. */
export function privacyPage(contact?: string): string {
  const mail = contact && `<a href="mailto:${escape(contact)}">${escape(contact)}</a>`;
  return `<h1>פרטיות</h1>
<p>Kakas מציג את המידע שלך מ-kakas.org בשעון Garmin, ואם בחרת בכך גם ב-Claude. לקריאה בלבד: הוא לא משנה דבר באתר. זה פרויקט עצמאי וחינמי, בלי פרסומות ובלי כלי מעקב. עודכן: 22.12.2026.</p>
<h2>מה השרת שומר</h2>
<ul><li>השם, כתובת האימייל ומזהה המשתמש שלך ב-kakas.org.</li>
<li>ההתחברות שלך ל-kakas.org (טוקנים, לא סיסמה). היא נותנת גישה לחשבון, והשרת משתמש בה רק כדי לקרוא.</li>
<li>רשומות של השעונים, הדפדפנים וחיבורי Claude שחיברת, ועוגיות שזוכרות את הדפדפן.</li></ul>
<h2>מה השרת לא שומר</h2>
<p>הלו"ז, המשימות, הפניות, הסקרים, הטפסים וההודעות נקראים מ-kakas.org בכל בקשה, עוברים דרך השרת ולא נשמרים בו.</p>
<h2>מה השעון שומר</h2>
<p>את הסיכום האחרון, טוקן חיבור וההגדרות. האפליקציה לא קוראת נתוני בריאות, כושר או מיקום. "ניתוק" בתפריט מוחק מהשעון את החיבור.</p>
<h2>למי המידע עובר</h2>
<ul><li>לשעון, דרך אפליקציית Garmin Connect בטלפון.</li>
<li>ל-Claude (Anthropic), רק אם חיברת אותו, ורק מה ש-Claude מבקש.</li>
<li>השרת פועל אצל Cloudflare, ששומרת לזמן קצר יומנים טכניים של בקשות (למשל שעה, כתובת הדף ושגיאות). ייתכן שהעיבוד נעשה מחוץ לישראל.</li></ul>
<p>המידע לא נמכר, ולא נמסר לאף אחד אחר.</p>
<h2>מחיקה</h2>
<p>ב<a href="/">דף החשבון</a>, "ניתוק הכול" מוחק מהשרת את ההתחברות, את השם ואת האימייל, ומנתק את השעונים ואת Claude. עשויות להישאר רשומות טכניות של חיבורים ישנים (מזהה המשתמש, ובחיבור ל-Claude גם השם), שלא נותנות גישה למידע.${mail ? ' אפשר לבקש למחוק גם אותן.' : ''}</p>
${mail ? `<h2>יצירת קשר</h2><p>לשאלות, לעיון במידע ולמחיקה: ${mail}</p>` : ''}
<div lang="en" dir="ltr"><h2>In English</h2>
<p>Kakas shows your own kakas.org data on a Garmin watch and, if you connect it, in Claude. It is read-only, free, and has no ads or tracking.</p>
<ul><li><strong>Kept on the server:</strong> your kakas.org name, email and user ID, your kakas.org session (tokens, never a password), records of the watches, browsers and Claude connections you linked, and cookies that remember your browser.</li>
<li><strong>Not kept on the server:</strong> your schedule, tasks, inquiries, polls, forms and messages. They are read on each request and passed on.</li>
<li><strong>Kept on the watch:</strong> the latest summary, a pairing token and the settings. The app reads no health, fitness or location data.</li>
<li><strong>Who receives data:</strong> your watch, through Garmin Connect; Anthropic, only if you connect Claude; and Cloudflare, which hosts the server and keeps short-lived technical logs. Nothing is sold or given to anyone else.</li>
<li><strong>Deleting it:</strong> "ניתוק הכול" (disconnect everything) on the <a href="/">account page</a> deletes your session, name and email. Technical records of old connections may remain (your user ID, and for Claude also your name); they give no access to data.${mail ? ` To have them deleted too, or for any question, write to ${mail}.` : ''}</li></ul></div>`;
}

export function errorPage(msg: string): string {
  return `<h1>משהו השתבש</h1><p>${escape(msg)}</p><p class="muted">אפשר לנסות שוב.</p>`;
}
