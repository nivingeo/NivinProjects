# Put PSO Timesheet on your iPad (or iPhone) from a Windows PC

You don't need a Mac or a paid Apple account. You need:

- a Windows 10 or 11 PC,
- the iPad and its USB cable,
- your normal free Apple ID (the one you use for the App Store),
- the file **PSOTimesheet-unsigned.ipa** that Claude sends you.

It takes about 20 minutes the first time and 2 minutes each week after.

> With a free Apple ID, Apple lets the app run for **7 days**. After that it won't open
> until you repeat Part 3 (step 4 onwards). Your timesheet lines are kept on the iPad,
> and anything saved to PSOhub is safe in PSOhub either way.

---

## Part 1. Get the PC ready (once)

1. If iTunes or iCloud came from the **Microsoft Store**, remove them first:
   Start > Settings > Apps > Installed apps, find iTunes (and iCloud), click ⋯ > Uninstall.
2. Open **https://sideloadly.io** in your browser.
3. On that page, use its links to download and install, in this order:
   - **iTunes for Windows (64-bit, web version)**,
   - **iCloud for Windows (web version)**,
   - **Sideloadly for Windows (64-bit)**.
   Click Next / Install through each installer with the normal choices.
4. Restart the PC.

## Part 2. Get the iPad ready (once)

1. Plug the iPad into the PC with the cable and unlock it.
2. If the iPad asks **Trust This Computer?**, tap **Trust** and enter the iPad passcode.
3. Developer Mode is switched on after the first install (Part 3, step 8),
   because the switch only appears once a sideloaded app is on the iPad.

## Part 3. Install the app (first time, and every 7 days)

1. Save **PSOTimesheet-unsigned.ipa** somewhere easy, such as your Desktop.
2. Plug in and unlock the iPad.
3. Open **Sideloadly**. At the top it should show your iPad's name. If it doesn't,
   unplug and replug, unlock the iPad, and tap Trust if asked.
4. Drag **PSOTimesheet-unsigned.ipa** onto the big IPA box in Sideloadly
   (or click the IPA icon and pick the file).
5. In the **Apple account** box, type your Apple ID email.
6. Click **Start**. Sideloadly asks for your Apple ID password: type it into
   Sideloadly's own box. If Apple sends a 6-digit code to your phone or iPad, type
   that code into Sideloadly too. (Sideloadly sends these only to Apple.)
7. Wait until the bottom of Sideloadly says **Done**. Leave the cable in until then.
8. **First time only, on the iPad:**
   - Settings > **Privacy & Security** > scroll to the bottom > **Developer Mode** > turn it on.
     The iPad restarts. After it starts, tap **Turn On** and enter the passcode.
   - Settings > **General** > **VPN & Device Management** > tap your Apple ID email
     under Developer App > **Trust** > Trust.
9. Open **PSO Timesheet** from the home screen and sign in to PSOhub as on Android.

## Part 4. Every week

When the app stops opening (or before the 7 days are up), plug in the iPad,
open Sideloadly and repeat **Part 3, steps 3 to 7** with the same file and Apple ID.
You don't need to redo Part 1, Part 2 or step 8.

## When something goes wrong

| What you see | What to do |
|---|---|
| Sideloadly doesn't show the iPad | Unlock the iPad, replug the cable, tap Trust. Make sure iTunes is the web version, not the Microsoft Store one. Restart the PC. |
| "Untrusted Developer" when opening the app | Do Part 3, step 8 (Trust). |
| "Developer Mode required" | Do Part 3, step 8 (Developer Mode). |
| The app opens and closes straight away after a week | The 7 days are over. Repeat Part 3, steps 3 to 7. |
| An error about the maximum number of apps or App IDs | A free Apple ID allows 3 sideloaded apps at a time and 10 new app IDs per week. Remove other sideloaded apps, or wait a few days. |
| Apple ID sign-in fails | Check the email and password. If you use a code from your phone, enter the newest one. |

## Meetings and reminders on the iPad

- **Meetings:** add your work email once in the iPad's Settings > Calendar > Accounts >
  Add Account > **Microsoft Exchange**, sign in, keep Calendars on. Then in the app open
  ⋯ > Meetings from Outlook and tap **Allow calendar access**. Only that work account is read.
- **Reminders:** allow notifications when the app asks. At 5, 6 and 7 PM on weekdays it
  reminds you (with a spoken message) if the day isn't filed. iPads don't vibrate.
- Open the app at least once a week (you will anyway when you reinstall), so the reminders stay set.

---

## Only if Claude can't reach GitHub: make the IPA yourself

Claude normally builds the IPA for you. If that isn't possible, GitHub's free cloud Macs can build it from your browser:

1. Sign up free at github.com, then click **+** (top right) > **New repository**, name it `psohub-ios`, choose **Private**, tick **Add a README file**, click **Create repository**.
2. Unzip **PSOTimesheet-iOS-source.zip** on the PC. Open the `psohub-ios` folder inside it.
3. In the repository, click **Add file > Upload files**, drag in everything from that folder **except** the `.github` folder, and click **Commit changes**.
4. Click **Add file > Create new file**. As the name, type `.github/workflows/ios.yml`. Open `.github\workflows\ios.yml` from the unzipped folder in Notepad, copy all of it, paste it into the big box, and click **Commit changes**.
5. Click the **Actions** tab. The build starts by itself (about 10 to 15 minutes). A green tick means it worked.
6. Click the finished run, scroll to **Artifacts**, and download **PSOTimesheet-ipa**. Unzip it to get **PSOTimesheet-unsigned.ipa**, then follow Part 3.
7. If the run shows a red cross, click it, open the failed step, copy the red error lines and send them to Claude.
