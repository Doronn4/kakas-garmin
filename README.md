# קקסיה: חיבור ל-Claude ולשעון Garmin

- [`server/`](server/README.md): שרת (Cloudflare Worker) שקורא מהקקסיה בשם המשתמש, לקריאה בלבד. משמש כ-connector מותאם (MCP) ב-Claude, וכ-backend לאפליקציית השעון.
- [`garmin/`](garmin/README.md): ווידג'ט ל-Forerunner 965. מציג Glance עם האירוע הבא ומסך מלא עם הלו"ז, משימות, פניות, סקרים והודעות.

השרת פרוס בכתובת `https://kakas-mcp.phototakeoutfix.workers.dev`.
