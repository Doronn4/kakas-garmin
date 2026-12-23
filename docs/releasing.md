# גרסה חדשה

כל שינוי נכנס ל-`main` דרך Pull Request, אחרי שהבדיקות עברו ובעל המאגר אישר. משם GitHub משחרר לבד, אחרי אישור אחד:

1. **לגרסה חדשה של השעון**, באותו Pull Request: מעלים את `version` ב-[`garmin/manifest.xml`](../garmin/manifest.xml), וכותבים מה חדש ב-`garmin/store/whats-new/<גרסה>.md` (ראו [שם](../garmin/store/whats-new/README.md)). לשינוי בשרת בלבד לא צריך כלום.
   - **לשינוי בדף החנות** (התיאור, הסמל, הבאנר וצילומי המסך) משנים את הקבצים ב-[`garmin/store/`](../garmin/store/listing.md#texts-and-images), גם בלי גרסה חדשה. לא משנים אותם באתר של Garmin: השחרור הבא שנוגע בדף החנות ידרוס את זה.
2. אחרי המיזוג, ב-[Actions ← Release](https://github.com/Doronn4/kakas-garmin/actions/workflows/release.yml) מחכה גרסה לאישור: **Review deployments** ← `release` ← **Approve and deploy**.
3. החבילה לשעון נבנית ונחתמת, השרת נפרס ונבדק, והגרסה ודף החנות נשלחים ל-Garmin. גרסה שנשלחה עוברת בדיקה של Garmin לפני שהיא מגיעה לשעונים.

משוחרר רק מה שחדש: השרת מושווה לתגית `server-live`, השעון לתגיות `v<גרסה>`, ודף החנות לתגית `store-live`. **Run workflow** במצב `check` בונה ומתחבר לכל השירותים, ולא משנה כלום.

## הגדרה חד-פעמית

ב-Settings ← Environments ← `release` (רק בעל המאגר, ולעולם לא בצ'אט):

| Secret | מה זה |
| --- | --- |
| `CLOUDFLARE_API_TOKEN` | טוקן מהתבנית "Edit Cloudflare Workers", מ-[dash.cloudflare.com/profile/api-tokens](https://dash.cloudflare.com/profile/api-tokens) |
| `GARMIN_USERNAME`, `GARMIN_PASSWORD` | החשבון שהאפליקציה בחנות שייכת לו. אימות דו-שלבי בחשבון יחסום את ההעלאה |
| `CONNECTIQ_DEVELOPER_KEY` | קובץ המפתח `developer_key.der` ב-Base64. זה חייב להיות המפתח שחתם על הגרסאות הקודמות |

ל-Garmin אין דרך רשמית להעלות גרסאות אוטומטית, ולכן ההעלאה משתמשת בקריאות של אתר המפתחים שלה ועלולה להפסיק לעבוד. אם היא נכשלת, החבילה נשארת ב-Artifacts של הריצה, ואפשר להעלות אותה ביד.
