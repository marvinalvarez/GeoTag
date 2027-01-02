# Changelog
## 0.29.0 - 29 Dec 2026
- A location set within 150 m of where the camera recorded the photo takes the camera's altitude into the sidecar.
- A new location within 150 m of the old one, without an altitude of its own, keeps the sidecar's altitude.
- Review XMPs warns about files that will lose their altitude.

## 0.28.1 - 28 Dec 2026
- When no photo is close in time, GeoTag suggests where the rest of the folder was taken, if 9 in 10 of its located photos are at one spot. A video edited days later now gets a card to confirm.
- The AI is always told the positions and dates of the other photos in the same folder, and the nearest in time when none is within three hours, so it does not ask you for them.
## 0.28.0 - 28 Dec 2026
- Videos (MOV, MP4, M4V) can be geotagged: listed with the photos, with their own GPS and recording time, suggestions, confirmation and writing. Video files are never changed.
- A video’s sidecar is “name.xmp”, or “name.mov.xmp” when a photo or another video has the same name.
- Videos show a frame and their length, and play in the large view (Space).
## 0.27.1 - 28 Dec 2026
- When one search names several places, a photo only takes one close to its own position (within 60 m of the nearest), and of those one the search is sure of. Before, the card took the first one listed, so photos at a shop 75 m from a bar were named after the bar.
- Names that differ only in punctuation, case or accents are written one way.
## 0.27.0 - 28 Dec 2026
- The photo search also covers photos to confirm that only lack a venue name: those the camera’s GPS already places. It searches each visit to a spot once, and the card shows the name it found, with the reason. Confirm writes it as the Place and keeps each photo’s own position.
- A receipt or other exact entry in Clues.csv names the place without a search. A name the search only guessed, or an approximate entry, gives a grey card that Select All leaves. A name more than 250 m from the photo is ignored.
## 0.26.0 - 28 Dec 2026
- To Confirm also holds the photos with doubtful camera GPS (on the suggestion cards, with Camera Is Right on an opened card) and, under From the camera, those whose GPS is only inside the photo or whose sidecar has no place names. Confirming a camera card keeps each photo's own position and adds the town and country.
- Every sidecar GeoTag writes has GPS. With names only, the photo's own position goes in if the sidecar had none.
- Confirming many places waits between town lookups and retries. A place whose town Apple does not give is not confirmed.
- Once written, a camera position is not doubted again.
## 0.25.3 - 27 Dec 2026
- A GPS position now counts instead of the country and city typed at the start: the AI is told the town and country of the pin, else of the selected photos, else of photos taken around them. What was typed at the start is only guidance, for photos with no position.
- The trip’s places are only sent for photos taken within three days of them, never for photos without a time, and only those within 150 km of the position when there is one. Before, photos taken elsewhere could be offered venues from the trip.
## 0.25.2 - 27 Dec 2026
- If a sidecar changes after the preview was made (FaceTag writing names, say), Write now writes nothing, brings the preview up to date and tells you. Before, those files were left alone and had to be written again.
- Review XMPs works the preview out again when you come back to GeoTag from another app.
- GeoTag also waits while FaceTag is writing names, not only while it is scanning, and FaceTag cannot write names while GeoTag writes.
## 0.25.1 - 27 Dec 2026
- Remove from List, in the folder’s menu (⋯ or right-click): takes the folder off the window and does not offer it at the next start. Photos, sidecars and what GeoTag saved for it are kept.
## 0.25.0 - 27 Dec 2026
- The AI is told where else the trip went, such as your hotel, not only the places near the time of the photo. Names, positions and dates only, not why they are known.
- A search that found no place is asked again when there is more to say: after you confirm places around those photos (a minute after the last one), or once for searches made before this version. At most three searches for the same photos. Stop still stops it.
## 0.24.0 - 27 Dec 2026
- To Confirm shows every photo without a location. After the places GeoTag is fairly sure of come "Less sure", for weak ideas, and "No idea yet", which opens the photos so that you can pick some and set them on the map.
## 0.23.0 - 27 Dec 2026
- Add your own pictures to a chat: paste (Command-V), drag them onto the panel, or the paperclip. They are kept with the chat.
- Click a shop or sight on the map to see what Apple Maps lists there: address, phone, website, photos and hours, with links to Google Maps and a web search. The Details button on a suggested place in the chat shows the same.
- Back, at the top (Command-[), returns to the page you were on, with its selection.
- Fixed: phone photos went to the AI as a picture too small to read a sign in. They go at up to 1600 pixels now.
- When Send this photo is off, the chat says the AI cannot see the photo.
## 0.22.0 - 27 Dec 2026
- Review XMPs, a page in the sidebar laid out as FaceTag's: every sidecar to be written, left alone or already right; for the one selected, the photo, the place on a map and what the file will say. Undo one or all, then Write, with a confirmation.
- It replaces the Write Locations button and its window. Command-S opens the page.
## 0.21.0 - 27 Dec 2026
- The AI chat is a panel on the right, on every page. The button at the top right, Command-K or Option-Command-B shows and hides it, and drag its edge to resize. A suggested place in it opens on the map.
- Double-click a photo to see it large in the window, as in FaceTag: Back or Esc returns, the arrow keys go to the next photo, a pinch zooms. It shows the suggestion, with Confirm, and the chat is about that photo.
## 0.20.0 - 27 Dec 2026
- Laid out as FaceTag: a sidebar with the pages, the folder, a Size slider and a Hover switch.
- To Confirm is a page of its own, a card for each place; select several to confirm them at once.
- A place now opens like a group in FaceTag: only its photos, all selected, with Back, All, None and Confirm. A click takes a photo out. When a row is done, the next one opens.
## 0.19.0 - 27 Dec 2026
- To confirm: when a folder opens, the suggestions are listed by place with sample pictures. Confirm sets a whole row; click a row to select its photos and take some out first.
## 0.18.4 - 27 Dec 2026
- Fixed: after a later answer in a photo’s chat, what the photo search had found was no longer suggested. Both are offered now.
## 0.18.3 - 27 Dec 2026
- A folder opens on No Location, or All Photos if every photo has one. Scan Again keeps your choice.
## 0.18.2 - 26 Dec 2026
- Fixed: a question asked with many photos selected was saved into every one of their chats. A chat now belongs to the photo you clicked, or to its group.
- Fixed: Command-A and Command-Z acted on the photos while you were typing. In a text box they now act on the text.
## 0.18.1 - 26 Dec 2026
- Fixed: the app froze in folders with many photos, and typing the country and city was very slow. Suggestions are now worked out once, not on every redraw.
## 0.18.0 - 26 Dec 2026
- Suggestions for the selected photos, each with Confirm: from photos taken just before or after, from photos that look alike (matched on this Mac), from Where you were and from the AI.
- One AI search serves photos taken within two minutes of each other, and none is made next to a photo with a known position.
- Search with Google Lens (right-click a photo) copies it and opens the page.
## 0.17.0 - 26 Dec 2026
- Photo search: after a scan, asks about the trip, then looks for each place in the background from what the photo shows. Results appear as they come, in the chats and under the photos.
## 0.16.0 - 26 Dec 2026
- Group photos you know were taken at one place (Command-G). A click selects the group, and it has one chat.
## 0.15.0 - 26 Dec 2026
- Ask AI: each photo has its own chat, and chats are saved. A speech bubble on a photo shows it has one.
- New Chat no longer deletes: it starts afresh below what was said.
## 0.14.0 - 26 Dec 2026
- At start, GeoTag asks "Continue with" the folder from last time, like FaceTag: Continue reads it again, Start Blank opens no folder. Locations you set are kept either way.
## 0.13.0 - 26 Dec 2026
- No more grouping by time: the column of groups and "New group after" are gone. All photos are in one list, oldest first.
- The counts are in the menu above the photos. Where you were lists the places of the whole folder.
## 0.12.0 - 24 Dec 2026
- About this place is now about the place you pinned by name, with a description if there is one, and stays on it.
- Sample photos below it: Apple's street view at the pin, and photos from Wikimedia Commons. Click one to see it larger.
## 0.11.1 - 24 Dec 2026
- Ask AI: every suggested place has its own Set Location button. The AI is told that it cannot save anything itself, after it had claimed so.
## 0.11.0 - 24 Dec 2026
- Rest the pointer on a photo to see it large beside the photos, with camera, exposure, time, location and anything odd. This replaces the tooltip.
- Ask AI is open at the right at first, and stays as you leave it.
## 0.10.0 - 23 Dec 2026
- Ask AI: a chat with Claude or Codex about where the selected photos were taken. Suggested places can be clicked to move the pin. Photos are sent only if you tick the box.
## 0.9.0 - 23 Dec 2026
- Where you were: places with a time, from receipts, a calendar or the photos themselves. A click puts the pin there and selects its photos without a location.
- Fixed: photos taken before the camera's clock was moved to the local time zone were sorted hours too late. Groups now go by the real time.
## 0.8.0 - 23 Dec 2026
- No Place Names: photos with good GPS get town, region and country looked up from their own position, or typed names. Their GPS is not written.
- Names already in a sidecar are shown in the list's details.
## 0.7.0 - 23 Dec 2026
- Place names in sidecars: place, town, region, country and code, suggested from the pin and editable. Names already there stay unless replaced.
- Fixed: Check GPS missed photos whose sidecar only repeats the camera's old position, as Capture One writes it.
- The preview warns if Capture One seems to have saved the sidecars.
## 0.6.0 - 23 Dec 2026
- Position Is Right in Check GPS: keeps the camera's position and takes the photos off the list. Saved in GeoTag only, with undo.
## 0.5.0 - 23 Dec 2026
- Check GPS on the map page: photos with an old or unreliable camera position, with their present location, a line to the pin and the distance.
## 0.4.0 - 23 Dec 2026
- Write Locations: preview, confirmation, and GPS written to .xmp sidecars. Reports page with undo.
- Sidecars are replaced in one step, with a backup and a journal, so a crash leaves either the old or the new one. Waits for FaceTag.
## 0.3.0 - 23 Dec 2026
- About this place: the destination and the sights near the pin, with text, picture and links, from Wikipedia and Wikivoyage.
- Pin Here moves the pin to a sight. Show Selected Photo's Place puts it where a photo with GPS was taken.
## 0.2.0 - 23 Dec 2026
- Map page: photo groups, picture grid, map with pin, place search, coordinates and map links, recent places, undo.
- App icon drawn by icon.swift, then sips and iconutil make AppIcon.icns.
- Locations are saved in GeoTag only. One is not used if its photo was replaced or edited since.
## 0.1.0 - 23 Dec 2026
- First version: scans one folder and shows GPS from photos and sidecars. Reads only.
