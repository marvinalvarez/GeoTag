# GeoTag
A macOS app that shows which photos and videos in a folder have GPS, lets you set and name the places for the others on a map, and writes them to .xmp sidecars for Capture One and other apps.
**Photo and video files are never changed.** Locations wait in ~/Library/Application Support/GeoTag/Drafts.json until you write them.

Needs macOS 15 or later and the Command Line Tools to build. The AI search and chat are optional and use your own `claude` or `codex` command-line tool.
Related: [FaceTag](https://github.com/marvinalvarez/FaceTag), which names faces in the same sidecars.

**Order of work:** names in FaceTag, then GeoTag, then import into Capture One. Loading a new sidecar for a photo that is already in a catalog can
erase its ratings and keywords. FaceTag cannot undo its own changes to a sidecar that GeoTag has edited since.

**Writing**
1. **Review XMPs** (Command-S) lists every sidecar that would be created or updated, with the photo, the place on a map and what the file will say. Nothing is written yet.
2. Press Write and confirm. Only the GPS and place name fields change; people, keywords and everything else in a sidecar stay.
3. The Reports page shows what was done and has Undo. A sidecar edited since then is left alone.

Works on APFS and Mac OS Extended drives, not on a NAS. A photo pair (NEF and JPG) shares one sidecar, so both need the same location.
Backups and reports are in ~/Library/Application Support/GeoTag/Runs.

At start GeoTag asks whether to continue with the folder from last time. Continue reads it again; Start Blank opens none. Remove from List, in the folder’s menu, takes it off; what was saved for it is kept.

Back, at the top (Command-[), returns to the page you were on before.

**Videos** (MOV, MP4, M4V) are handled like photos: they are on the same pages, get the same suggestions and are written the same way. A play badge shows the length.
Double-click plays one (Space starts and stops). The AI and look-alike matching see one frame, taken a second in. An iPhone video has its own GPS, so it is under
From the camera; Android videos have it only if the phone’s camera saves location. A video’s sidecar is “name.xmp”, or “name.mov.xmp” if a photo has the same name,
as with a Live Photo, so each can have its own location. This is how LightCraft names them. Android videos give their time in UTC and are shown that way.

**Map page**
1. All photos of the folder are in one list, oldest first. The window is laid out as FaceTag's: pages and the folder in the sidebar, with Size and Hover at the bottom. **To Confirm** shows a card for each place GeoTag can
suggest, then Less sure for weak ideas and No idea yet for the rest, so that every photo without a location, or with doubtful GPS, is there. **From the camera** holds photos whose own GPS is not in their sidecar yet, or whose sidecar has no place names; confirming keeps each photo's position and adds the town and country, with the venue name if the card has one. A card opens its photos, all selected: click one to take it out, then Confirm. The next place opens when one is done;
the back arrow or Esc returns. Tick several cards to confirm them at once. **Photos** has the grid and the map. A folder opens on No Location (All Photos if none is missing one); the menu above the list switches to All Photos, Check GPS or No Place Names, with a count for each.
2. Select photos: click, Command-click, Shift-click, Select All or Select Missing.
3. Place the pin: click the map (a click on a shop or sight also shows what Apple Maps lists there, with Use This Place to take its name), search for a place, paste coordinates or a full Google or Apple Maps link, use Recent, or right-click a photo that has a location.
4. Photos you know were taken at one place can be grouped first: select them and press Group (Command-G). They then stay together with a number,
   a click selects them all (Option-click only one), and they share one chat. Ungroup is Shift-Command-G.
5. Set Location (Command-Return). Command-Z takes it back. Remove deletes a location set in GeoTag.

**Large preview:** rest the pointer on a photo, as in FaceTag. It appears over the map, never over the photos, and goes when the pointer leaves.
It shows the camera and exposure, the time, the location and, in yellow, anything odd. Clicks go through it.

**Where you were** (under the photos) lists places known for the time of the photos in the folder. Click one: the pin goes there and its photos without a location
are selected. Check them, then press Set Location; nothing is set by itself. "Approximate" means the exact spot is a guess. The list is read from
~/Library/Application Support/GeoTag/Clues.csv, a private file that is not made by GeoTag, on every scan. Its first line is
`from,to,place,latitude,longitude,approximate,why`; times need a time zone (2025-06-08T13:19:00+01:00), approximate is yes or empty.

**Suggestions** (under the photos, with photos selected) list places to choose from, each with why, and Confirm gives one to the photos. They come from
photos taken just before or after, the rest of the same folder when almost all of it was taken at one spot, photos that look alike (Apple’s image matching, on this Mac; on one trip a match this close was within 150 m
84% of the time and within 1 km 96%, and about 1 photo in 5 had one), Where you were and the AI. The best one shows under each photo after "≈".
Right-click a photo, Search with Google Lens, to try a free web reverse image search by pasting it there.

**Photo search** looks for the place of photos without a location (or with a doubtful one) from what they show. After the first scan of a folder GeoTag asks
for the country, city and anything else you remember, then searches in the background, two at a time, with Claude or Codex and the web. A group counts as one.
It also names the venue for photos the camera’s GPS already places: one search for each visit to a spot, unless a receipt in Clues.csv names it. Cards from the camera then show the name and why; a guess gives a grey card.
A search that found no place is made again when more places around it are confirmed, at most three times. Each result goes into that chat at once, and the suggested name appears under the photo after "≈". Nothing is set until you do it. Stop at the bottom of
the window stops it, also for later starts; Find Places starts it again. A small copy of each photo goes to Anthropic or OpenAI and counts towards your
plan. It is not a Google Lens style search for copies of the picture.

**Double-click** a photo to see it large in the window: Back or Esc returns, the arrow keys walk, a pinch zooms, and the suggestion can be confirmed there.

**Ask AI** is a panel on the right of every page (the button at the top right, Command-K or Option-Command-B shows and hides it). It is a chat with Claude or Codex about the selected photos.
Each photo has its own chat, saved for later; a small speech bubble on a photo shows it has one. The chat shown is that of the photo you clicked last, or of
its group. Other selected photos are not part of it: group photos to give them one chat. With none selected there is a chat of its own for the folder. New Chat starts afresh and keeps what was said above. Describe what you remember, answer its questions, and click a
suggested place to put the pin there, or press Set Location on its card to give it to the selected photos. The AI cannot set anything itself. If Apple Maps knows the place under the same name
within 5 km, its position is used; otherwise the suggestion says that the position is the AI's, so check it. An answer takes 5 to 60 seconds.
- Sent with every message: the chat, the pin, names and times of the selected photos, positions of photos taken near that time (or the nearest ones), the places and dates of the other photos in the same folder with the folder’s name, and Where you were
  (which can mention receipts), and the other places of the trip with their dates. Tick Send this photo to add copies of up to 5 of them, at most 1600 pixels, without metadata. It is off at first.
- Your own pictures (signs, screenshots, receipts): paste with Command-V, drag them onto the panel or use the paperclip, up to 4 a question. They are sent
  even with Send this photo off, and go again with later questions of that chat. Copies are kept in ~/Library/Application Support/GeoTag/ChatPictures.
- It runs the `claude` or `codex` tool on this Mac with your own sign-in and counts towards that plan. Codex is also found inside the ChatGPT app.
- The tools run in an empty folder and may only search the web: no files, commands, or your own settings and connections. GeoTag saves chats in
  ~/Library/Application Support/GeoTag/Chats.json, by folder path, never beside the photos. Neither tool saves a session on this Mac.

**Write place names** fills in place, town, region, country and country code for the pin, to edit before Set Location. Empty fields are not written.
If a sidecar already names another place, all its names stay, unless you tick Replace in the preview. Untick Write place names for GPS only. The pin's
position is sent to Apple to find the town.

**No Place Names** (the menu above the photos) shows photos that have good GPS but no names. Look Up finds town, region and country for each selected
photo at its own position (sent to Apple rounded to about 100 m, about one place a second). Use Names at Right gives them the names in the fields
instead, for example to add the sight. The position is not changed; a sidecar without GPS gets the photo's own. Photos with doubtful GPS are left out until you have checked them.

**Check GPS** (the menu above the photos) shows only photos whose camera position is probably wrong: more than 5 minutes from the photo's time, marked
as not reliable, or exactly 0, 0. They are yellow. Select some: a white ring marks where they are now, and a dashed line leads to the pin. Set Location
moves them. A photo leaves the list once it has a location from you or a sidecar with another position (Capture One copies the camera's). Position Is Right takes it off the list and keeps
the camera's position; nothing is written for it. Command-Z takes that back, or later: All Photos, right-click, Check GPS Again.

**About this place** shows the town or area and the sights within 2.5 km of the pin, from Wikipedia and its travel guide Wikivoyage. A star or
"Tourist sight" means the travel guide lists it under See or Do. Click one to read about it, Pin Here to move the pin to it. If you pinned a
place by its name, the panel is about that place, also when nothing is written about it. Below are Apple's street view at the pin, where there is one, and photos
from Wikimedia Commons; click one to see it larger. When a pin is placed, Wikipedia, Wikidata and Commons get its name and its position rounded to about 100 m,
and Apple gets the position for the street view. Your photos are never sent. Untick it to turn it off.

Green is GPS from the photo or its sidecar, orange is a location set in GeoTag. The map and place search come from Apple and need the internet:
Apple receives the map area, the search text and the names of places an AI suggests, never photos. Coordinates can be entered without it.

- Build and install: `./build.sh` (to ~/Applications). Tests: `./test.sh`. Needs only the Command Line Tools.
- Command line: `geotag scan FOLDER [--csv NEW_FILE]` (in .build/release)

| Shown | Meaning |
|---|---|
| No GPS | Neither the photo nor its sidecar has a position |
| Camera GPS / Sidecar GPS | Only that one has a position |
| Both agree | Within 2 m |
| Camera and sidecar differ | Capture One shows the sidecar's position |
| Broken GPS | Incomplete or impossible values, or a sidecar that cannot be read |
| Old or wrong GPS time | The camera's fix is more than 5 minutes from the photo's time |
| Odd or no time zone | Differs from most photos in the folder (sorted by the real time), or was not written |

Subfolders are included. Links, hidden files, Capture One folders and files that are only in the cloud are not read.
