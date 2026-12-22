# DuckSort & DuckDevelop Stream Deck+ Plugin

Localhost-only companion bridge for **Elgato Stream Deck+** (8 LCD keys, 4 rotary dials, dial in-presses, and 4 touchscreen tap zones).

## Ports
- **DuckSort:** `http://127.0.0.1:47123` (enable in **Settings → Stream Deck+**)
- **DuckDevelop:** `http://127.0.0.1:47124` (enable in **Photo → Stream Deck+…**)

## Endpoints
- `GET /state` — live photo, rating, flag, zoom, tab, Auto Enhance & Before/After status
- `GET /catalog` — full action & tag catalog (auto-populated from your DuckSort tags)
- `GET /profile` — your configured 8 LCD keys + 4 dials (`rotateActionID`, `pressActionID`, `touchTapActionID`)
- `POST /command` — `{ "action": "<id>", "delta": 0.1 }`
