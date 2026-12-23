# קקסיה: חיבור ל-Claude ולשעון Garmin

- [`server/`](server/README.md): שרת (Cloudflare Worker) שקורא מהקקסיה בשם המשתמש, לקריאה בלבד. משמש כ-connector מותאם (MCP) ב-Claude, וכ-backend לאפליקציית השעון.
- [`garmin/`](garmin/README.md): ווידג'ט ל-Forerunner 70, 165, 170, 245 Music, 265, 265S, 645 Music, 745, 945 ו-965, ל-Venu 2, 2S ו-Sq 2 ול-vívoactive 5 ו-6. מציג Glance עם האירוע הבא, ומסך בית עם האירוע שקורה עכשיו (וכמה זמן נשאר לו), שפותח את הלו"ז, ועם מה שפתוח והודעות, בחמישה עיצובים לבחירה.

השרת פרוס בכתובת `https://kakas-mcp.doronm.workers.dev`.

## גרסה חדשה

כל שינוי נכנס ל-`main` דרך Pull Request, אחרי שהבדיקות עברו ובעל המאגר אישר. משם GitHub משחרר לבד, אחרי אישור אחד:

1. **לגרסה חדשה של השעון**, באותו Pull Request: מעלים את `version` ב-[`garmin/manifest.xml`](garmin/manifest.xml), וכותבים מה חדש ב-`garmin/store/whats-new/<גרסה>.md` (ראו [שם](garmin/store/whats-new/README.md)). לשינוי בשרת בלבד לא צריך כלום.
2. אחרי המיזוג, ב-[Actions ← Release](https://github.com/Doronn4/kakas-garmin/actions/workflows/release.yml) מחכה גרסה לאישור: **Review deployments** ← `release` ← **Approve and deploy**.
3. החבילה לשעון נבנית ונחתמת, השרת נפרס ונבדק, והגרסה נשלחת לחנות של Garmin. אחרי שהיא נשלחה, Garmin בודקת אותה לפני שהיא מגיעה לשעונים.

משוחרר רק מה שחדש: השרת מושווה לתגית `server-live`, והשעון לתגיות `v<גרסה>`. **Run workflow** במצב `check` בונה ומתחבר לכל השירותים, ולא משנה כלום.

### הגדרה חד-פעמית

ב-Settings ← Environments ← `release` (רק בעל המאגר, ולעולם לא בצ'אט):

| Secret | מה זה |
| --- | --- |
| `CLOUDFLARE_API_TOKEN` | טוקן מהתבנית "Edit Cloudflare Workers", מ-[dash.cloudflare.com/profile/api-tokens](https://dash.cloudflare.com/profile/api-tokens) |
| `GARMIN_USERNAME`, `GARMIN_PASSWORD` | החשבון שהאפליקציה בחנות שייכת לו. אימות דו-שלבי בחשבון יחסום את ההעלאה |
| `CONNECTIQ_DEVELOPER_KEY` | קובץ המפתח `developer_key.der` ב-Base64. זה חייב להיות המפתח שחתם על הגרסאות הקודמות |

ל-Garmin אין דרך רשמית להעלות גרסאות אוטומטית, ולכן ההעלאה משתמשת בקריאות של אתר המפתחים שלה ועלולה להפסיק לעבוד. אם היא נכשלת, החבילה נשארת ב-Artifacts של הריצה, ואפשר להעלות אותה ביד.
