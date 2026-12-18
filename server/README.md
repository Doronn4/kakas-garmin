# Kakas MCP

שרת MCP לקריאה בלבד של הקקסיה (kakas.org), לשימוש כ-connector מותאם ב-Claude (ווב, דסקטופ ואייפון).

השרת פועל בשם המשתמש, עם ההתחברות שלו לקקסיה. הוא רואה רק מה שהמשתמש רואה באתר, כי הרשאות מסד הנתונים של האתר (RLS) חלות עליו כרגיל. אין בו מפתח שירות, ואין כלי שכותב, מוחק או שולח משהו.

## הכלים

| כלי | מה הוא עושה |
| --- | --- |
| `get_my_profile` | מי אני: שם, תפקיד, צוות ופלוגה |
| `get_schedule` | לו"ז ליום או לכמה ימים: פלוגתי, צוותי, מערך ואישי |
| `get_logistics_tasks` | משימות לוגיסטיקה לפי תאריכים, ומה שעוד ממתין בפלוגה |
| `list_inquiries` / `get_inquiry` | פניות, כולל סימון מה לא נקרא, ושרשור ההודעות של פנייה |
| `list_forms` | טפסים פתוחים, ואיזה מהם עוד לא מילאתי |
| `list_polls` | סקרים פתוחים, והאם כבר הצבעתי |
| `search_links` | חיפוש בקישורים של הפלוגה, של הקורס ושל המערך |
| `list_messages` | הודעות ועדכונים פעילים |

## התחברות

ברירת המחדל היא **הדבקת קוד חיבור** (`SIGN_IN` לא מוגדר, או `paste`), ואין צורך בשום שינוי באתר:

1. בדף `https://<כתובת-ה-worker>/help` יש סימנייה (בוקמרקלט) והוראות לשמור אותה ב-Safari באייפון.
2. מתחברים ל-kakas.org ב-Safari ולוחצים על הסימנייה. היא מציגה ומעתיקה את קוד החיבור (ה-refresh token של Supabase), ואז מנתקת את הדפדפן הזה מהאתר בלי לבטל את ההתחברות בשרת. ההתחברות עוברת ל-MCP בלבד, כי אסור ששניהם ישתמשו באותה התחברות. מתחברים מחדש לאתר כרגיל.
3. ב-Claude, במסך האישור של ה-connector, מדביקים את הקוד. השרת מחליף אותו מיד בהתחברות חדשה, כך שהקוד שהודבק כבר לא שימושי.

הקוד שווה ערך להתחברות לחשבון. מדביקים אותו רק במסך האישור, לא בצ'אט.

**אפשרות נוספת: התחברות עם Google** (`SIGN_IN = "google"` ב-`vars`). במקום להדביק קוד, מסך האישור מעביר להתחברות Google של האתר. לשם כך מישהו עם גישה לפרויקט ה-Supabase של האתר צריך להוסיף את כתובת ה-Worker ל-Authentication ← URL Configuration ← Redirect URLs: `https://<כתובת-ה-worker>/**`.

## פריסה ל-Cloudflare

צריך חשבון Cloudflare (החינמי מספיק) ו-Node 22 ומעלה.

```sh
npm install
npx wrangler login
npx wrangler kv namespace create OAUTH_KV   # להעתיק את ה-id שמודפס אל wrangler.jsonc
npx wrangler deploy
```

אופציונלי: כדי לזכור את מסך האישור לכל דפדפן במשך 30 יום:

```sh
openssl rand -base64 33 | npx wrangler secret put CONSENT_SECRET
```

אחרי הפריסה, הכתובת של ה-connector היא `https://<כתובת-ה-worker>/mcp`.

## הוספה ל-Claude

1. ב-claude.ai (מהדפדפן): Settings ← Connectors ← Add custom connector.
2. שם: `קקסיה`, כתובת: `https://<כתובת-ה-worker>/mcp`.
3. Connect ← במסך האישור מדביקים את קוד החיבור (ראו "התחברות" למעלה).
4. ה-connector מופיע מעצמו גם באפליקציה באייפון.

## איך זה בנוי

- `src/index.ts`: ה-Worker. שרת OAuth עבור Claude (`@cloudflare/workers-oauth-provider`), מסך אישור, מעבר להתחברות Google של Supabase (PKCE) ונקודת `/mcp`. ה-session של Supabase נשמר מוצפן ב-KV ומתחדש כש-Claude מחדש את הטוקן שלו.
- `src/tools.ts`: הכלים. השאילתות מחקות את אלה שהאתר עצמו שולח, כולל הכותרת `x-acting-company` והסינון לפי פלוגה וקורס.
- `src/supabase.ts`: לקוח קטן ל-Auth ול-REST של Supabase.

## בדיקה מקומית

```sh
node test/mock-supabase.mjs &                                    # Supabase מדומה
(cd test && npx wrangler dev -c wrangler.test.jsonc --port 8787) &
node test/e2e.mjs                                                # רישום, אישור, הדבקת קוד, כל הכלים, חידוש טוקן
# מצב Google: להריץ את wrangler dev עם --var SIGN_IN:google, ואז MODE=google node test/e2e.mjs
```

הבדיקה רצה מול נתונים מדומים. מבנה הטבלאות נלמד מהקוד הציבורי של האתר, ולכן מול הנתונים האמיתיים ייתכן שיידרשו התאמות קטנות בשמות שדות.
