# קקסיה: חיבור ל-Claude ולשעון Garmin

- [`server/`](server/README.md): שרת (Cloudflare Worker) שקורא מהקקסיה בשם המשתמש, לקריאה בלבד. משמש כ-connector מותאם (MCP) ב-Claude, וכ-backend לאפליקציית השעון.
- [`garmin/`](garmin/README.md): ווידג'ט ל-Forerunner 70, 165, 170, 245 Music, 265, 265S, 645 Music, 745, 945 ו-965, ל-Venu 2, 2S ו-Sq 2 ול-vívoactive 5 ו-6. מציג Glance עם האירוע הבא, ומסך בית עם האירוע שקורה עכשיו (וכמה זמן נשאר לו), שפותח את הלו"ז, ועם מה שפתוח והודעות, בחמישה עיצובים לבחירה.

השרת פרוס בכתובת `https://kakas-mcp.doronm.workers.dev`.
