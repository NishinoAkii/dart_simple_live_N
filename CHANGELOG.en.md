# Changelog

## 1.29.2 (12915)

### New

- On iOS 26 and later, a "Liquid Glass" switch in Appearance settings (off by default) turns navigation bars, floating buttons, and player controls into glass (#6).

### Improved

- YouTube: chat is available in the waiting room before a scheduled stream starts.
- YouTube: the scheduled start time now shows its time zone.

### Fixed

- Fixed occasional black flashes in the live picture on Windows (#9).
- Fixed unreadable filter chip labels on the Following page and replay lists in the light theme.

Happy New Year!

## 1.29.1 (12905)

### Fixed

- Fixed Kick replays not playing.

## 1.29.0 (12904)

### New

- On Linux the app adds itself to the application menu on first start and opens share links. It updates itself and can go back to the previous version.
- Linux and macOS now support multiple windows, mute and minimize (with a restore shortcut, X11 only on Linux), and dropping links into the window.
- On Linux, web login works when WebKitGTK is installed, touch-swiping on the left side of the video changes the screen brightness, and you can choose the GPU.

### Improved

- Super Chat and gift cards on the video can be swiped away to the side; taps and vertical swipes still go to the video (#6).
- On Linux, a missing libmpv now shows how to install it instead of closing, and the interface prefers the system's Chinese fonts.
- On Linux and macOS the device key is kept in the system keychain (Linux needs secret-tool).
- On macOS, a capture or recorded danmaku folder you picked stays writable after the app is reopened.
- Subscriptions and live sources received through LAN or WebDAV sync are no longer added automatically. They wait for confirmation on the Live source subscriptions page; live sources are installed after you review their permissions.

### Android TV

- Twitch, Kick and YouTube are now on TV. They are hidden by default; turn them on in Settings → Interface → Platform (#7). You can also play Kick streamers' past broadcasts and clips.
- New ExoPlayer playback engine for TVs that play sound without picture or keep stalling (#4). The usual player stays the default. The app switches to ExoPlayer when the picture stays black, decoding keeps failing or playback stalls repeatedly, and returns to the usual player at the next start. You can also choose an engine in Settings.
- Automatic recovery from playback problems: on a corrupted picture the app reloads the stream, then tries another line, then software decoding. A frozen picture triggers a reconnect, a line that fails to open is skipped, and the app remembers the line that works.
- New: pause (the remote's play/pause key), manual refresh, volume boost, video info, catch-up speed, sleep timer, a "remember last" quality option and advanced player settings. Auto pause in the background now has an on/off switch.
- The TV shows Super Chats and gift cards; hide them with the 0 key or from the menu. Danmaku can show emotes, release at an even pace, drop repeats, wait a set delay per platform, and use a chosen font weight and top/bottom margins. New read-only chat panel, gifts and rankings, viewer count and voice room view.
- You can view and remove blocked words and blocked users on the TV, and set danmaku options per room and per platform.
- WebDAV sync and live source subscriptions. Fill in the server address, account and subscription URL from a phone by scanning a QR code on the TV; live sources also sync over the local network. Subscriptions and live sources received by sync are added only after you confirm them on the TV.
- Local network sync is now encrypted and also carries follow tags, notes, watch time and blocked users. New Douyu QR login and YouTube device-code sign-in (after setting credentials); the TV stores accounts encrypted.
- Filter follows by status or tag, group them by platform, tag, or status, sort them several ways, pick a display style, and search by name (pinyin included). When a followed streamer with live alerts enabled goes live, a notice appears in the top-right corner; press the menu key to switch to that room.
- Watch time statistics. History shows the cover, title and category, and you can delete single entries. Search keeps a history, opens a room number directly and also looks through follows and history.
- Interface in Simplified Chinese, Traditional Chinese and English; translations for other languages can be downloaded.
- In-app updates and a debug log; download the log on a phone by scanning a QR code.

### Fixed

- Restoring a WebDAV archive without settings no longer resets local settings to defaults; only accounts are merged.
- WebDAV auto sync pulls the cloud archive first on the first connection. A newer cloud archive is pulled first rather than overwritten. Signing in or switching addresses no longer counts as a local change.
- Sync categories turned off on this device keep their existing cloud content on upload.
- LAN sync rejects data over 32 MB. In overwrite mode, invalid data leaves local data unchanged.
- Fixed an error when choosing the heaviest danmaku font weight; that option has been removed.
- Fixed accounts not being saved after the device key file was damaged. The damaged file is kept as device.key.bad.
- Douyu login renewal saves newly issued credentials, and older synced credentials no longer overwrite newer local ones.
- Fixed a "sync failed" message when a phone sent follows to the TV over the local network.
- Fixed memory growing steadily on TV while danmaku was shown for a long time.

## 1.28.6 (12817)

### New

- Keyboard control on desktop: the arrow keys move the selection, Enter opens it and Space opens its menu. In a live room, ← and → switch the side panel tabs, and ↑ and ↓ pick a room in the Follow tab.
- Desktop quick mute, on Esc by default, silences every window; press it again to restore the sound. On Windows it can be set to Mute and minimize, which hides all windows from the taskbar; press again within 10 seconds or open the app again to bring them back. In fullscreen, Esc still exits fullscreen.

### Improved

- In portrait, the streamer info and tab bar are translucent and float over the chat list, so more chat fits.
- Fullscreen now shows the current time on the right of the top bar.
- Android: the player bar now has a picture-in-picture button, so you no longer need to go fullscreen first.
- All three can be turned off in Room settings.

## 1.28.4 (12807)

### Fixed

- Fixed a timestamp error that kept Douyu rooms from playing when the device clock was wrong.

## 1.28.3 (12806)

### New

- Kick rooms have a new Replays tab for browsing and playing the streamer's past broadcasts and clips, with the chat shown alongside. The tab also works while the room is offline. The replay player can take screenshots, record the screen and export danmaku (ASS).
- Kick edge selection looks up Kick video servers through Alibaba and Google public DNS and uses the fastest one. Lookups carry no account data, and it works on direct connections only. On by default; turn it off in Room settings.

### Improved

- Kick live streams switch to a new connection when the current one slows down, so playback is smoother at startup and during long sessions.
- Kick keeps more buffer while catch-up is on.

### Fixed

- Fixed slow brightness response when swiping on iOS.
- Fixed brightness and volume swipes on the video not working properly on phones in portrait.

## 1.28.2 (12805)

### Improved

- Kick live streams play much more smoothly.

### Fixed

- Fixed some minor issues.

## 1.28.0 (12803)

### New

- Douyu high-energy danmaku and Huya headlines appear on the SC tab.
- Douyu and Douyin have a new "Audio only" quality. While listening, the app switches to it to save data and switches back when the video returns; this can be turned off in Room settings.
- Volume boost up to 300%, chosen in Room settings. On phones, keep swiping up after the system volume reaches its maximum to make the sound louder.
- Rooms can be opened from outside links and shares. Room settings decide whether a link switches rooms right away while you are watching or asks first.
- Follow management: aliases, pinning and starred follows, several tags per follow and manual sorting, plus "Clean up follows" (follows not watched for a long time) and "Move to another platform".

### Improved

- Better in-app updates on iOS.

### Fixed

- Douyin short links are recognized without the trailing "/".
- Editing or deleting a tag after reordering tags no longer leaves duplicate tags.

### Other

- The repository has been renamed to dart_simple_live_N and the live source repository to dart_simple_live_N-sources. The old addresses redirect to the new ones.

## 1.27.12 (12720)

### New

- Watch time on the Me page: the time spent watching each room in this app, shown for this week, this month, this year or all time, and synced with the watch history.
- The Douyu, YouTube and Twitch home pages can load more.

### Improved

- When a page of a list does not fill the screen, the next page loads automatically; scrolling the mouse wheel at the bottom of a list also loads more.
- Douyin and live-source categories keep loading when a page does not fill the screen.
- The Follow page and Twitch categories have only one page and no longer show "Load more".

## 1.27.10 (12710)

### New

- "Ranking positions" in the user card of a room: shown when the user is on a ranking such as the contribution ranking, the guard list, the fan club or the gift ranking of the current stream. It lists each ranking with the user's position. Choosing one opens that ranking on the Gifts tab, scrolls to the user and highlights them; in full screen the ranking opens in a pop-up.

### Improved

- Douyu fan badges are coloured by level tier, with a gold border from level 41, following the website. When a room has its own badge icon, the icon is shown before the badge name.

## 1.27.9 (12709)

### Improved

- When the selected line cannot be opened, the next line is played directly instead of showing "Reconnecting", and a notice appears once in the chat (for example "Line 1 could not be played. Switched to line 2"). Reconnection after a stream drop starts from the line that last played, and lines that could not be opened are tried last.

### Fixed

- Windows: after a screen with a slider (such as Danmaku settings or the volume control) had been opened, clicking the window could make the app crash. Flutter 3.50 sends accessibility updates from such screens that the Windows engine rejects, and programs that look up screen elements on each click (screen readers, input methods, translation tools) then hit a null pointer in the engine. Accessibility updates are now made complete before they reach the engine, and the engine's hit test has an added null check.

## 1.27.8 (12708)

### New

- "Use logged-in account for playback" switch under Quality in Room settings, on by default. When it is off, qualities and stream URLs are requested as a guest.
- Douyu: quality and stream requests include the login information, so that the qualities available to logged-in users can be obtained ([#3](https://github.com/NishinoAkii/dart_simple_live_N/issues/3))
- Huya login, to obtain the qualities available to logged-in users.
- When a platform provides a different quality from the one selected, the quality button shows the quality actually playing and a quality notice appears in the chat.
- YouTube live supports 1440p and 4K (VP9). On computers they are selected automatically when "Default quality" is "Highest"; on phones, tablets and TV they must be selected manually. iOS system Picture in Picture does not support VP9, so it plays the highest H.264 quality instead.
- "Update all" in Live source subscriptions checks every subscription and updates the live sources that have a new version.
- Qualities on Twitch, Kick and YouTube are sorted by resolution and frame rate. On Twitch, a notice appears in the chat when the selected quality requires a login or a subscription.

### Fixed

- After a failed switch, repeated switches or a switch during reconnection, the displayed quality name could differ from the actual picture.
- "Default quality" could select "Audio only".
- Bilibili: after startup, streams were requested as a guest until the account check had finished, and a risk-control response during the account check was mistaken for an expired login and logged the account out.
- iOS system Picture in Picture did not work on Douyu with 蓝光4M selected.
- After "Debug mode" was turned on, stream-related logs were not recorded until the app was restarted.
- On computers, requests to Kick placed the login token in command-line arguments.
- With "Use HTTPS links" on, local relay addresses (such as YouTube's) were also changed to https, which prevented playback.
- With several windows open, saving a live source's cookies and data in one window could overwrite what another window had just written, which could cause the login of a live source to be lost.
- Bilibili live streams could freeze after playing for some time and did not recover. The player now reconnects automatically when the picture has stopped for 20 seconds without buffering.
- After quitting on a computer with no extra windows open, the next start still offered to open an earlier group of extra windows. It now offers to open the room that was being watched when the app was closed, and shows no prompt if that room had already been left. The setting has been renamed "Reopen last room at startup".

## 1.27.7 (12707)

### New

- The player's bottom bar on phones has a sound button in the same place as the volume button on computers. Tap it to mute or unmute. Raising the system volume while muted unmutes the player.
- When the certificate check fails while connecting to a danmaku server (for example, Twitch reports Hostname mismatch), a hint suggests checking your proxy's DNS settings.
- Added the missing Linux package (x64, tar.gz archive). It needs libmpv installed on the system.

### Fixed

- Fixed the Douyu QR login failing with a login renewal error ([#3](https://github.com/NishinoAkii/dart_simple_live_N/issues/3))
- A low player volume set on a computer was synced to phones, leaving streams silent there, and the volume keys could not bring the sound back. On phones the player volume now follows the system volume, and the player volume is no longer synced between devices.

## 1.27.6 (12706)

### New

- When you enter a Bilibili room, the chat shows the recent messages that the platform keeps.
- The gift ranking of the current stream takes more factors into account, so the order is more accurate.
- After a search, the cursor stays in the box so you can keep typing (search page, follows page and chat search in a room). On phones, tapping outside the box hides the keyboard.

## 1.27.5 (12705)

### New

- Extra windows minimize and come back with the main window. You can turn this off in Desktop settings, under Extra windows.
- On Windows 11, Alt+Tab can hide the extra windows in a snap group or show only the group. Set it in the same section. It is off by default.

## 1.27.4 (12704)

### New

- Tapping a chat user shows which streamer their fan badge belongs to (Bilibili, Douyu, Huya). On Bilibili and Douyu you can go to that streamer's room.
- On the Windows zip build, you are asked whether to install an update once it has downloaded. Progress is shown, and you choose whether to reopen the app.
- New Twitch icon.

### Fixed

- On the Windows zip build, updates were downloaded but never installed. Version 1.27.1 or earlier needs one manual download and unzip.
- Files left over from earlier updates are removed at startup.
- Extra windows stay connected to the main window after the computer sleeps.

## 1.27.1 (12701)

### New

- Reopening the last set of extra windows restores each window, the main window included, to how it was closed: position, size, sound, danmaku, quality, Fill window, keep on top and the chat panel.
- A room opened in a new extra window uses that room's last volume, mute, danmaku on/off, quality, audio output, Fill window and window size.
- A room's remembered mute state takes precedence over "Mute new extra windows", and unmuting restores the previous volume.
- You can change the WebDAV server address on the sync page without logging in again. Previous addresses appear in the field's dropdown, and the list is encrypted and synced with the archive.

### Fixed

- After switching rooms, unfinished loads from the previous room (info, SC, stream addresses) no longer end up in the new room or remove a Douyin follow.
- Refreshing while a room is still loading no longer opens a second danmaku connection.

## 1.27.0 (12700)

### New

- Fill window on desktop: the picture fills the current window without changing its size. The button is between PiP and Full screen in the bottom bar.
- Reopening the last set of extra windows restores each window's Fill window and keep-on-top state.
- Accounts, tokens, cookies and the WebDAV password are now stored encrypted. Plain values left by the original app or older versions are still read and are encrypted at the next start.
- A Hardware decoding switch in the player settings, which applies to the current window for this session only.
- The video info has a Format line, and the server list shows each server's CDN node.

### Fixed

- Bilibili HLS streams broke up after a while, and refreshing did not help. Segments now download through a local relay, and the stream reopens by itself when the streamer restarts it.
- When the picture keeps failing to decode, the app retries the stream, then switches servers, then falls back to software decoding, and says so in the chat.
- Bilibili servers now list FLV first.
- In the follows list, "Live" no longer wraps to the next line when the name is long.

## 1.26.0 (12600)

### New

- Screenshots and recording in the live room, at the right of the top bar and next to the lock button in fullscreen. For screenshots you choose which layers and which area to capture. Recording saves the stream as it is, up to 2 minutes, or as a GIF. You can save, copy or delete the result (videos can't be copied on phones).
- A button next to Back shows or hides the video info; pick what it shows under Room settings.
- In-app updates: the app checks for a new version at startup, or when you tap Me → Check for updates, and verifies the SHA-256 of the download before installing.
- The Check for updates page can set a translation source for downloading and updating interface translations.
- A keep-on-top button in the live room on desktop.
- Up to 6 extra windows. Each remembers its own position, size and sound settings, and the last set can be reopened in one go. New extra windows start muted, each can use its own audio output, and they close together with the main window.

### Fixed

- On desktop, the lower half of the live room's More menu turned into a grey area that could not be used.
- On Windows, a window snapped to a screen edge reopened slightly off.

The Windows 7 package does not include in-app updates or keep on top.

## 1.24.0 (12400)

First version, based on upstream Simple Live 1.11.7. The following was added or improved compared with upstream. Some of these features have not yet been tested on real devices or in real live rooms.

### Platforms and live sources

- Three new platforms, Twitch, Kick and YouTube, where you can browse recommendations and categories, search, watch streams and read the live chat. A Twitch or Kick room link can be pasted into the search box to open the room.
- Live source subscriptions (Me → Live source subscriptions) add new platforms through JavaScript scripts, and updating a script does not require reinstalling the app. Before a script is installed or updated, the app lists the permissions it needs and asks you to confirm any new ones. How to write a script is described in [doc/live_source_api.md](doc/live_source_api.md) (in Chinese).
- The available sources are AcFun, Kuaishou, Steam and 88zhibo (sports). Subscription URL: `https://gist.githubusercontent.com/NishinoAkii/7ef617aacd2b81be3a337db6ae33cdaa/raw/index.json`

### Search and follows

- Search offers combined results, direct jumps to a room number, suggestions as you type (pinyin and initials work too) and a search history.
- You can log in with Douyu, Twitch, Kick and YouTube accounts and import your follows from them. Twitch subscriber or Turbo accounts can also watch restricted qualities after logging in.
- With "Go-live alerts" turned on for a followed room, the app shows a system notification when the stream starts, and tapping it opens the room.
- The follows page can be grouped by source, tag or live status, sorted in several ways and searched by name (pinyin included). It also offers compact list and card layouts.
- Switching to the follows page checks which streamers are live.

### Watching

- When a stream drops or stalls, the app reconnects automatically and switches lines if needed. On a slow network it waits a little longer before reconnecting.
- "Speed up to catch up" (off by default) plays slightly faster when too much is buffered, keeping the picture close to live.
  - You can set the target buffer (2 s by default, 0.5 to 10 s) and the max speed (1.5x by default, 1.01x to 2x).
  - It starts once the buffer is more than 1 s above the target and speeds up more the further behind it is (about 2x at 5 s over), never above the max speed. Back within the target, playback returns to normal speed.
  - It goes by the lowest buffer level of the last 10 seconds, so segmented streams such as Twitch and Kick don't speed up every time a segment arrives, and at least 4 s always stay buffered.
  - On a stall it returns to normal speed at once and pauses catching up: 15 s for segmented streams, 5 s for others.
- The control bar has a pause button. "Audio only" plays just the sound and shows the streamer's card in place of the video; on phones it keeps playing with the screen locked.
- Quality can be set to "Remember last", stored separately for Wi-Fi and mobile data.
- The stream pauses or lowers its volume when another app plays sound, and pauses when headphones are unplugged (Android, iOS). The "Play alongside other apps" setting turns this off.
- Android has a "Fullscreen orientation" setting. On iOS, danmaku also appear in the picture-in-picture window.
- "Show video info" overlays the frame rate, bitrate and similar details on the video.
- Some live rooms are now displayed in a different way.

### Danmaku and chat

- Emotes appear as images for Bilibili, Douyu, Huya, Douyin, YouTube, Twitch (including 7TV, BTTV and FFZ) and Kick (including 7TV). Turn off "Show emote images in danmaku" in the danmaku settings to show them as text.
- The whole chat history is kept (up to 100,000 messages by default) and can be searched in the room.
- Tapping a message shows the user's fan badge, level and roles. From there you can copy or search the message, or show only that user's danmaku.
- You can block a user (permanently, for the current visit or for a set time) and add notes to users. Both work by user ID, so they still apply after a name change.
- The "Gifts" page lists every gift, and paid gifts and Super Chats pop up in the lower-left corner of the video. The "Rankings" page shows the contribution rankings that some platforms provide, and on every platform a ranking of the gifts received during the current stream.
- During co-streaming, PK or multi-guest sessions, a tag in the lower-left corner of the video shows the type and the avatar and name of whoever joined (the other streamer in a PK). When people are queuing, tap the tag to see the queue.
- Live figures from the platform, such as viewer and like counts, appear next to the streamer's name.
- A room announcement card sits at the top of the chat: the title, the streamer's announcement (or the room description when there is none) and how long the stream has been live. It can be folded into a small bar or closed for the current room, and it folds itself in that room once the chat fills the panel or you scroll the chat; turn off "Show room announcement above chat" in the settings to hide it.
- "Danmaku smoothing" buffers messages that arrive in bursts and shows them at an even pace. Scrolling danmaku also move more smoothly than before.
- New settings: "Filter repeated danmaku", "Danmaku delay", "Colored danmaku", "Colored usernames" and "Show badges before names".
- Danmaku and chat settings can be applied to a single room or a single platform.
- Danmaku can be exported as ASS subtitle files. An "OBS bridge" for OBS and similar tools is also available, off by default.

### Desktop

- On Windows, up to 4 live rooms can be open in separate windows.
- Keyboard shortcuts: F fullscreen, D danmaku on/off, M mute, R refresh, C collapse chat, Space pause. Every key can be changed.
- The app remembers window position and size, and "GPU preference" chooses which graphics card to use.
- The side panel in a live room can be resized by dragging.
- On Windows, video is rendered directly with Direct3D 11, which lowers CPU use. Crashes on exit are fixed, as are crashes and frozen video while watching on NVIDIA graphics cards.

### Sync and other changes

- WebDAV auto-sync (off by default) keeps one archive per day in the cloud, up to 10.
- The watch history shows each room's cover, title and live category.
- When devices in different time zones sync, watch history and follow times are converted to the local time zone.
- LAN sync is encrypted when both devices run this version. With the official app, content is still sent in plaintext, but accounts are never sent.
- Platform accounts, cookies and the WebDAV password are stored encrypted in backups and exported settings.
- The interface is available in Simplified Chinese, Traditional Chinese and English, and translations for other languages can be imported. To install the Japanese or Spanish translation, enter the translation list URL `https://gist.githubusercontent.com/NishinoAkii/7ef617aacd2b81be3a337db6ae33cdaa/raw/translations.json` under "Me → Appearance settings → Language → Download from URL", then pick the language.
- With "Debug mode" on, the app keeps logs, and "Export logs" saves them in one step when something goes wrong.
- Watching uses less CPU, and memory grows more slowly during long sessions.
