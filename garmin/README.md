# קקסיה ל-Garmin (Forerunner 965)

ווידג'ט לשעון שמציג נתונים מהקקסיה, קריאה בלבד:

- **Glance**, בלולאת המסכים של השעון: האירוע שקורה עכשיו או הבא בתור ("10:00 שיעור ניווט"), ומתחתיו מה פתוח ("פניות 2 · משימות 1").
- **מסך מלא**, בלחיצה על ה-Glance: הלו"ז של היום, פניות שלא נקראו, משימות לוגיסטיקה, סקרים וטפסים פתוחים, הלו"ז של מחר והודעות אחרונות.
  - גלילה: UP/DOWN או החלקה.
  - START: רענון.
  - לחיצה ארוכה על UP: תפריט עם רענון וניתוק.
- **רענון ברקע** כל 15 דקות, כך שה-Glance מעודכן גם בלי לפתוח את האפליקציה.

הנתונים מגיעים מהשרת `https://kakas-mcp.phototakeoutfix.workers.dev` (אותו שרת של ה-connector ל-Claude), דרך אפליקציית Garmin Connect בטלפון. השעון שומר רק את טוקן הצימוד ואת הסיכום האחרון.

![תצוגה מקדימה](preview.png)

## בנייה והתקנה ב-Windows (פעם אחת)

1. **התקנת הכלים**
   - [Visual Studio Code](https://code.visualstudio.com/).
   - **Connect IQ SDK Manager** מ-[developer.garmin.com/connect-iq/sdk](https://developer.garmin.com/connect-iq/sdk/). מתחברים עם חשבון Garmin, מורידים את ה-SDK העדכני, ובלשונית Devices מורידים את **Forerunner 965**.
   - ב-VS Code, ב-Extensions: מתקינים את **Monkey C** של Garmin.
2. **מפתח מפתח (Developer Key).** ב-VS Code: `Ctrl+Shift+P` ← `Monkey C: Generate a Developer Key`. עושים את זה פעם אחת, ושומרים את הקובץ במקום קבוע.
3. **פתיחת הפרויקט.** File ← Open Folder ← התיקייה `kakas-garmin`.
4. **בדיקה בסימולטור (מומלץ).** `Ctrl+Shift+P` ← `Monkey C: Run` ← בוחרים `fr965`. בסימולטור אמור להופיע מסך הצימוד עם קוד. אפשר לחבר אותו כבר מהסימולטור (ראו "חיבור" למטה), כי הסימולטור ניגש לאינטרנט דרך המחשב.
5. **בנייה לשעון.** `Ctrl+Shift+P` ← `Monkey C: Build for Device` ← `fr965` ← בוחרים תיקייה. נוצר קובץ `kakas-garmin.prg`.
6. **העתקה לשעון.** מחברים את השעון בכבל. ב-Explorer הוא מופיע כ-"Forerunner 965". מעתיקים את קובץ ה-`.prg` אל `Internal Storage\GARMIN\Apps`, ומנתקים את הכבל.
7. **הוספה ללולאת ה-Glance**, אם הוא לא מופיע מעצמו: בשעון, מתצוגת השעה לוחצים DOWN, גוללים לסוף ← עריכה ← הוספה ← Kakas.

אם הבנייה נכשלת, מעתיקים את הודעת השגיאה המלאה מ-VS Code ושולחים אותה ל-Claude.

## חיבור (צימוד)

1. פותחים את Kakas בשעון. מוצג קוד בן 8 ספרות וכתובת.
2. באייפון, ב-Safari, מוציאים קוד חיבור עם הסימנייה ("קוד לקלוד"). אם עוד אין סימנייה, ההוראות נמצאות ב-`https://kakas-mcp.phototakeoutfix.workers.dev/help`. כל חיבור צריך קוד חדש: הקוד שהודבק ב-Claude כבר לא תקף.
3. נכנסים ל-`kakas-mcp.phototakeoutfix.workers.dev/w`, מקלידים את הקוד מהשעון, מדביקים את קוד החיבור ולוחצים "חיבור השעון".
4. תוך כמה שניות השעון עובר לנתונים.

אם ההתחברות לאתר מסתיימת (למשל, כשהאתר מנתק את כל ההתחברויות), השעון חוזר למסך הצימוד ומחברים מחדש.

## מבנה

| קובץ | תפקיד |
| --- | --- |
| `source/KakasApp.mc` | האפליקציה ושירות הרקע (רענון כל 15 דקות) |
| `source/Store.mc` | אחסון: הטוקן והסיכום, כתובת השרת ושורות ה-Glance |
| `source/Glance.mc` | ה-Glance |
| `source/MainView.mc` | המסך המלא, הצימוד והתפריט |
| `source/Rtl.mc` | עברית מימין לשמאל: גלישת שורות וסדר תצוגה |
| `resources/fonts/` | גופני Heebo בעברית (SIL Open Font License), נוצרים עם `tools/make_font.py` |
| `resources/settings/properties.xml` | כתובת השרת (`ServerUrl`) |
| `tools/preview.py` | תצוגה מקדימה של המסכים בלי ה-SDK: `python tools/preview.py tools/sample-summary.json .` |

הקוד נכתב בלי גישה ל-SDK של Garmin, ולכן לא עבר קומפילציה. ייתכן שיידרשו תיקונים קטנים בבנייה הראשונה.
