# Kakas MCP

שרת MCP לקריאה בלבד של הקקסיה (kakas.org), לשימוש כ-connector מותאם ב-Claude (ווב, דסקטופ ואייפון).

השרת מתחבר עם חשבון ה-Google של המשתמש בקקסיה, ופועל בשמו. הוא רואה רק מה שהמשתמש רואה באתר, כי הרשאות מסד הנתונים של האתר (RLS) חלות עליו כרגיל. אין בו מפתח שירות, ואין כלי שכותב, מוחק או שולח משהו.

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

## מה צריך מצוות האתר (חובה)

ההתחברות עוברת דרך Supabase של האתר. לכן מישהו עם גישה לפרויקט צריך להוסיף את כתובת ה-Worker לרשימת הכתובות המותרות:

Supabase ← Authentication ← URL Configuration ← Redirect URLs ← להוסיף:

```
https://<כתובת-ה-worker>/**
```

למשל `https://mcp.kakas.org/**` או `https://kakas-mcp.<account>.workers.dev/**`.

בלי זה, Supabase יחזיר את המשתמש לאתר עצמו במקום ל-Claude, והחיבור לא יושלם. אין צורך לשנות שום דבר אחר באתר או במסד הנתונים.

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
3. Connect ← מסך אישור ← התחברות עם Google של הקקסיה.
4. ה-connector מופיע מעצמו גם באפליקציה באייפון.

## איך זה בנוי

- `src/index.ts`: ה-Worker. שרת OAuth עבור Claude (`@cloudflare/workers-oauth-provider`), מסך אישור, מעבר להתחברות Google של Supabase (PKCE) ונקודת `/mcp`. ה-session של Supabase נשמר מוצפן ב-KV ומתחדש כש-Claude מחדש את הטוקן שלו.
- `src/tools.ts`: הכלים. השאילתות מחקות את אלה שהאתר עצמו שולח, כולל הכותרת `x-acting-company` והסינון לפי פלוגה וקורס.
- `src/supabase.ts`: לקוח קטן ל-Auth ול-REST של Supabase.

## בדיקה מקומית

```sh
node test/mock-supabase.mjs &                                    # Supabase מדומה
(cd test && npx wrangler dev -c wrangler.test.jsonc --port 8787) &
node test/e2e.mjs                                                # רישום, אישור, התחברות, כל הכלים, חידוש טוקן
```

הבדיקה רצה מול נתונים מדומים. מבנה הטבלאות נלמד מהקוד הציבורי של האתר, ולכן מול הנתונים האמיתיים ייתכן שיידרשו התאמות קטנות בשמות שדות.
