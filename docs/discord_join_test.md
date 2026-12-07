# Two-player Join test (Discord "Ask to Join"), about 20 minutes

Two players on two PCs: the **host** (you) and the **joiner** (your tester). Beta 3 is the test (your decision,
2026-11-26: "beta3 is the test"): "Join through Discord" is **on by default in beta 3**, so there is nothing to switch
on. Multiplayer still runs on Steam; Discord only passes your game to the joiner's game, like Steam's "Join Game".
Background: docs\discord_presence.md section 15.

## Setup (both players, once)

1. Install beta 3.
2. Open the Discord desktop app and sign in. You two must be Discord friends. Check that Discord > User Settings >
   Activity Privacy > "Share your detected activities with others" is on.
3. Be friends on Steam too.

To turn Join off on one PC (not needed for the test): Launcher > **Settings** > Game folder > **Open folder**, open
`x64\stonehearth_expanded`, and put the line `discord_join=0` in a text file named `features.user.ini` there. Deleting the line
turns Join on again.

## The test

**Host:**
1. Start the game and load a town.
2. Click the **Multiplayer Menu** button in the game's menu bar, open its settings, turn on remote connections and set
   max players to **3**. Click OK.
3. Open **Settings > System**.
   - Pass: there is a row "Join through Discord" set to **Ask me**.
   - Fail: no such row (check that no `features.user.ini` with `discord_join=0` is in `x64\stonehearth_expanded`).

**Joiner:**
4. Start the game. Stay at the **title screen**.
5. In Discord, open the host's profile.
   - Pass: the host's card says "Playing Stonehearth Expanded", shows "(1 of 3)" and has an **Ask to Join** button.
   - Fail: no Ask to Join button.
   - The "Get Stonehearth Expanded" button is hidden while Ask to Join is shown. That is expected.
6. Click **Ask to Join**. Leave Discord in front of the game afterwards (do not click the game).

**Host:**
7. Discord shows the request, as a notification or in your DM with the joiner. Click **Invite to Join** there.
   - Fail: no request appears in Discord.

**Joiner:**
8. Do nothing and wait up to a minute.
   - Pass: your game leaves the title screen, loads (mod sync if needed) and you arrive in the host's town. Both
     Discord cards then show "(2 of 3)".
   - Pass (window, release plan item 30): as soon as the host invites, the game's **taskbar button flashes** and keeps
     flashing until you click it, or the game comes to the front by itself. Note which of the two you saw. Clicking
     the flashing button brings the game up and the flashing stops.
   - Fail: nothing happens, or an error appears; or the game stays behind Discord with no flashing taskbar button.
   - Optional, once more with the game **minimized** before Ask to Join: the button flashes (or the game comes back up
     by itself).

**Host:**
9. Settings > System > "Join through Discord": set it to **Off**.
   - Pass: within about 20 s the Ask to Join button is gone from your card (the joiner checks).
   - Then set it back to **Ask me**.
10. In the Multiplayer Menu settings, set max players to **2** (the game is now full).
    - Pass: no Ask to Join on your card (the joiner checks).

**Result:** PASS when steps 3, 5, 7, 8, 9 and 10 pass. Otherwise FAIL: note the step number and what you saw.

## After the test (both players)

- Send these two files: the newest `<game>\stonehearth_expanded\logs\<date_time>\hook.log`, and `<game>\stonehearth.log`. The
  lines that matter start with `discord join:` or `discord:`. They never contain a Steam ID or the join code. The
  launcher's Bug report button collects both.
- If step 5 fails, the host's hook.log shows how far Join got. When it works, it has all three lines:
  - `discord join: the game is open to joins through Steam - Join can be offered on the card`
  - `discord join: Discord took both join subscriptions (ACTIVITY_JOIN, ACTIVITY_JOIN_REQUEST)`
  - `discord join: Discord took the card with a join secret - Ask to Join can show on it`
- The joiner's hook.log has one line per join about the window: `discord join: the game window ... flashes in the
  taskbar until it is brought up; ...` with "Windows kept it in the back" or "Windows brought it to the front" (or
  "already in front - no flash"). The flash alone can be turned off with `discord_join_flash=0` in the same
  `features.user.ini` (Join itself stays on).
- On a pass, Join stays on. On a fail, the coordinator can turn it off for everyone with one line in the hook
  (stonehearth_expanded.cpp: `bool discordJoin = true;` becomes `false`) in the next build; until then a player can turn it
  off with `discord_join=0` (see Setup).

## Not in this build

- Discord cannot start a game that is not running, so both games must be running before step 5.
- If the joiner is inside a town when the host invites, the join waits up to 3 minutes for the joiner to go back to
  the main menu. There is no message about it in the game.
