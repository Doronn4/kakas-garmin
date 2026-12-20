# קקסיה: חיבור ל-Claude ולשעון Garmin

- [`server/`](server/README.md): שרת (Cloudflare Worker) שקורא מהקקסיה בשם המשתמש, לקריאה בלבד. משמש כ-connector מותאם (MCP) ב-Claude, וכ-backend לאפליקציית השעון.
- [`garmin/`](garmin/README.md): ווידג'ט ל-Forerunner 965 ול-Venu 2. מציג Glance עם האירוע הבא, ומסך בית עם שלושה אריחים (היום, לטיפול, הודעות) שכל אחד פותח מסך משלו.

השרת פרוס בכתובת `https://kakas-mcp.phototakeoutfix.workers.dev`.
