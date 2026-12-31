# Getting watch and scale data into Apple Health

The recap reads Apple Health and nothing else. A watch or scale counts only once its own app has saved to Health. The app
shows this guide itself (`Views/Dashboard/RecapGuide.swift`): **Health → Yearly Recap → Found in Apple Health → Add data
from a watch or scale**, and on the page shown when Health is empty.

## Google Health (Fitbit)

Read on an iPhone 16 Pro Max with iOS 27.2.1 on 2026-12-31. Google's help page names the menu "Apps and services". On
the iPhone that is only the heading, and the button is "Partner apps".

1. Open **Google Health** and tap the device icon at the top. The page is called **Connections**.
2. Tap **Partner apps**, then **Apple Health**, and connect it. When asked how much to sync, choose the **full history**,
   not the past 30 days.
3. On Apple's page allow every type, both to read and to write. Reading and writing are separate switches, and the sync
   goes both ways only with both on. If Apple asks how far back, choose all recorded data.
4. Back on the Apple Health page in Google Health, tap **Sync data**.
5. Keep Google Health open for a while, with the iPhone unlocked.
6. Return to the recap. It reads Health again by itself.

**To check the switches later:** Health app → **Sharing** → **Apps** → **Google Health**. Google Health only links there
("Manage data and access").

**To check that everything arrived:** the guide in the app lists each app and device with its first and last day of the
year. If Google Health starts only about 30 days ago, disconnect Apple Health in Google Health, connect it again and
choose the full history. Its connection page has no setting for this.

## Why the first check found almost nothing

- Before the connection was made, Health held no Fitbit data at all. The Fitbit had been syncing with Google only.
- After it was made, Google Health sent the newest days first. An early look found 3 days.
- It then stopped at about 30 days. Every type ended 26 to 31 days back, and neither "Sync data" nor five minutes
  on that page added a day. All
  switches were on, so permissions were not the cause. Droid Life describes a choice at setup, "Past 30 Days vs. Full
  History": <https://www.droid-life.com/2026/08/03/google-health-adds-full-apple-health-sync/>. **Not yet confirmed on a
  device:** that connecting again offers the choice and brings the older days.
- The recap kept what it had read when it was opened. It now reads Health again when the person comes back.

Google documents a three-month limit for the other direction (Apple Health into Google Health) and nothing about how far
back it writes: <https://support.google.com/googlehealth/answer/17037331>. The same page lists heart rate variability as
read-only, so Fitbit's HRV does not reach Health.

## Other devices

| App | Seen in Health |
|---|---|
| Zepp Life (Xiaomi scale) | Weight, body fat, lean mass, body mass index |
| Huawei Health | Steps, distance, energy, heart rate, blood oxygen, sleep with stages, workouts, weight |

Turn on Apple Health in the device's own app and allow every type. Days recorded by two devices count once.
