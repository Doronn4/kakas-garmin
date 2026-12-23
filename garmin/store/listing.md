# Connect IQ store listing (public app)

New versions are uploaded by the Release workflow (see [releasing.md](../../docs/releasing.md)), with the
text in [whats-new/](whats-new/README.md). The rest of the listing is by hand, as below.

What to enter at <https://apps.garmin.com/developer/upload>. The package comes from
`tools/build-store.ps1 -Public`. Do **not** tick "Beta App". The images show made-up data only:
never upload a screenshot of a real schedule.

## Before submitting

- [ ] Whoever runs kakas.org agreed, in writing, to a public app that uses the site's name and data.
      (Garmin's guidelines ask for permission to use someone else's name.)
- [ ] The server is deployed with the privacy page, so
      <https://kakas-mcp.doronm.workers.dev/privacy> is live.
- [ ] The current version was tried on a real watch, including an alert before an event.

## Fields

| Field | Value |
| --- | --- |
| Category | Tools |
| Collects user data | Yes. Privacy policy: `https://kakas-mcp.doronm.workers.dev/privacy` |
| ANT+ profiles | No |
| Regional limits | Yes: Israel only |
| Hero image | `hero-1440x720.png` |
| Cover image | `cover-500.png` |
| Device icon (optional) | `icon-128.png` |
| Screen images | `screen-1-home.png` … `screen-6-settings.png` |
| Email address | `CONTACT_EMAIL` in `server/wrangler.jsonc`. It is shown publicly |
| Source code URL | Empty |
| App migration (new watches added by Garmin) | No: each watch needs its layout checked first |
| Earns money | No |

## עברית

**Title:** קקסיה

**Description:**

הקקסיה על השעון: הלו"ז, המשימות וההודעות שלך מ-kakas.org, לקריאה בלבד.

האפליקציה מיועדת רק למי שיש לו חשבון ב-kakas.org. בלי חשבון אי אפשר להשתמש בה.

מה יש בה:
• האירוע שקורה עכשיו או הבא בתור, ומה פתוח, ישר בלולאת המסכים של השעון (בשעונים שתומכים ב-Glance)
• הלו"ז של היום, עם שעות ומיקומים, וציר זמן צבעוני של היום ומחר
• מה מחכה לטיפול: פניות, משימות, מועדי הגשה, סקרים, טפסים ומשובים
• ההודעות האחרונות
• תזכורת 5, 10 או 15 דקות לפני כל אירוע, ותדריך בוקר עם שעת האירוע הראשון

איך מתחילים:
1. פותחים את האפליקציה בשעון. קישור לחיבור מגיע לטלפון.
2. מתחברים פעם אחת בדפדפן, לפי ההוראות בדף.
3. תוך כמה שניות הנתונים בשעון.

מה צריך: טלפון מחובר לאינטרנט עם אפליקציית Garmin Connect. הנתונים מתעדכנים בערך כל 15 דקות.

האפליקציה בעברית. טקסט התזכורות באנגלית, כי בגופן של השעון אין עברית.

חינם, בלי פרסומות. פרויקט עצמאי, בלי קשר ל-Garmin. תמיכה: באימייל שבדף הזה, כשמתאפשר.

**What's New:** הגרסה הציבורית הראשונה.

## English

**Title:** Kakas

**Description:**

Your kakas.org schedule, tasks and messages on your watch. Read-only.

This app is only for people who have a kakas.org account. Without one, it shows only the pairing screen. The app is in Hebrew.

What it shows:
• The event now or next, and what is open, in the glance loop (on watches with glances)
• Today's schedule with times and places, and a colour timeline of today and tomorrow
• What needs your attention: inquiries, tasks, deadlines, polls, forms and feedback
• The latest messages
• A reminder 5, 10 or 15 minutes before each event, and a morning brief with the time of the first one

Getting started:
1. Open the app on the watch. A pairing link arrives on your phone.
2. Sign in once in the browser, following the page.
3. Your data appears on the watch within seconds.

Requires a phone with Garmin Connect and an internet connection. Data refreshes about every 15 minutes.

Free, with no ads. An independent project, not affiliated with Garmin. Support: by the email on this page, as time allows.

**What's New:** First public version.
