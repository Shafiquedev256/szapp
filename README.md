# S&Z Alarm

Android alarm for Structure & Zones alerts (Flutter screens, native Kotlin alarm service).

## Set up from your phone
1. Create an empty **private** repository on github.com, with a README so it has a `main` branch.
2. In the repository: Settings > Secrets and variables > Actions. Add these four secrets
   using the values in your signing backup: `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`,
   `KEY_ALIAS`, `KEY_PASSWORD`. (Use the browser's "Desktop site" if a menu is missing.)
3. Add file > Upload files: upload `sz-alarm-source.zip` and commit.
4. Code > Codespaces > Create codespace on main. In its terminal run:

       unzip -o sz-alarm-source.zip && rm sz-alarm-source.zip && git add -A && git commit -m "Add app" && git push

5. Delete the codespace. Open the Actions tab and watch "Build APK".

Never upload the signing backup to the repository.

## Build and install
Every push to `main` builds; you can also use Actions > Build APK > Run workflow.
Download the APK from Releases, open it and allow "install unknown apps".
Later builds install over it (same key, higher version code).

## Phone permissions
The app opens a setup screen after sign-in: notifications, full-screen alerts, battery
optimisation exemption and autostart. Turn alarm volume up, then use Settings > Test alarm.

## How it behaves
* The master switch is off after install. While off, the app makes no alert, pair or zone requests
  (signing in and out still work).
* Force-stop, a powered-off phone or no internet prevent ringing.
* After a reboot, monitoring resumes once you unlock the phone for the first time.
* While the phone is unlocked and in use, Android shows a banner with Stop instead of the full page.
  The sound still loops.

## Check on a real phone
- [ ] Sign in
- [ ] Test alarm, locked, app swiped away
- [ ] A real alert, locked, app swiped away
- [ ] Still ringing after 5 minutes, until Stop
- [ ] 8 hours locked, then a real alert
- [ ] Reboot, unlock, real alert
- [ ] Switch off: no checks, no ringing (also after reboot)
- [ ] Second build installs as an update

## Market structure
In Settings > Starting points, enter the EA API key. Points A and B are fetched from contoler.vercel.app and
saved on the phone. Structure is calculated from cTrader candles and drawn only for pairs that have them.

## Volume profile
On the chart, the bar-chart button sets up two profiles:
* **Visible range**: the candles on screen; it follows every scroll and zoom.
* **Session**: one profile per forex day (17:00 New York) or week. Day profiles need H1 or lower, week
  profiles H4 or lower. Untouched earlier POCs can be extended until price returns to them.

The **fixed range** drawing tool measures any stretch: drag across it, then move either edge. It is saved per pair.

Each profile shows the point of control (POC), the value area (VAH and VAL, 68/70/80 %), rising and falling
volume, high and low volume nodes and the developing POC. Long-press a row to read its volume.

Volume is cTrader **tick volume** (price changes), not traded lots: forex has no central exchange. The
rising/falling split follows each candle's direction; it is not order-flow delta. A candle's volume is shared
evenly over its high to low, so the app uses finer candles than the chart's when it can; the chart names the
timeframe used.

## Updates
Install a new APK over the old one. Keep the same four signing secrets and never uninstall first.

## Editing zones
Needs the matching update of the contoler server; deploy that first.
* Zones tab: **Add zone**, or the menu on a zone card to edit or delete it. Home cards have the same menu.
* Chart: draw a rectangle, select it and tap **Save as zone**.

An edited or added zone is marked manual: the EA no longer updates its touched, confirmed or invalidated
status. Change the status yourself in the editor. Alarms on this phone follow zone changes within about a minute.

## Position tools
The arrow buttons on the chart add a long or short position: tap for a 1:2 setup, or drag from the entry to
the target. Select it to drag the entry, target, stop or right edge. It is saved per pair and places no orders.

## Trades
Draw a long or short position, select it and tap **Take trade**. The app places no orders: it records what you
trade in MT5. The receipt button on Home opens open trades, history and statistics.

* Monitoring must be on for alerts and for copying trades to the server.
* The phone rings when TP or SL is reached, and on an M15 MSS against the trade. Confirm the close yourself:
  cTrader prices can differ slightly from Exness.
* Dollar figures assume a USD standard account, and can be typed over.
* Trades are kept on the phone and copied to the server. Needs the matching contoler update; deploy that first.

## History download
Settings > cTrader and history download: choose one pair or all, and 1 to 10 years. A broker may hold less,
especially on M5.
