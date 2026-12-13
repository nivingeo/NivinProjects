# PSO Timesheet: install on your iPhone or iPad

PSO Timesheet is our company app for filling in PSOhub timesheets. It isn't on the App Store, so it's
installed on each person's device directly. It works on iPhone and iPad with iOS 17 or later.

## Step 1. Send your device ID (once)

The app only opens on devices registered in advance, so first send Niv your device's ID (called the UDID).

**On a Windows PC:**
1. Install **iTunes** from Apple's website (apple.com/itunes) if you don't have it.
2. Plug your iPhone or iPad in with its cable, unlock it, and tap **Trust** if asked.
3. In iTunes, click the small phone/iPad icon near the top left, then **Summary**.
4. Click the **Serial Number** text once or twice until it changes to **UDID**.
   Then choose **Edit > Copy** (or press Ctrl+C) to copy it.

**On a Mac:** plug in the device, open **Finder**, click the device in the sidebar, then click the grey text
under its name until the UDID shows. Right-click it and choose **Copy UDID**.

Send Niv: the UDID, your name, and whether it's an iPhone or iPad (for example *"00008110-001A2B3C4D5E6F70, Ali, iPhone"*).
Please don't use websites that offer to read your UDID; the steps above are enough.

## Step 2. Install the app (when Niv sends the file)

Niv sends you **PSOTimesheet-adhoc.ipa** (it may come in a zip: unzip it first).

**With Sideloadly on a Windows PC** (free, no Apple ID needed for this file):
1. Install iTunes from Apple's website (not the Microsoft Store), then Sideloadly from **sideloadly.io**.
2. Plug in and unlock your device. Open Sideloadly; your device's name shows at the top.
3. Drag **PSOTimesheet-adhoc.ipa** onto Sideloadly.
4. Open **Advanced Options** and set the signing mode to **Normal install** (the file is already signed,
   so Sideloadly mustn't sign it again). Leave the Apple account box empty.
5. Click **Start** and wait for **Done**.

**Or with a link, if Niv sends one:** open the link on your iPhone or iPad **in Safari** and tap **Install**.

## Step 3. Open it

Find **PSO Timesheet** on your home screen and sign in with your PSOhub email and password.
It keeps working for a year; Niv sends a new file before then.

| What you see | What to do |
|---|---|
| "Unable to install" or "integrity could not be verified" | Your device isn't in this build yet. Check you sent the UDID, then ask Niv for the newest file. |
| "Developer Mode required" | Settings > Privacy & Security > Developer Mode > On, restart, tap Turn On. Tell Niv too. |
| The app stops opening after a long time | The yearly file has run out. Ask Niv for the new one. |

**Meetings (optional):** to see your Outlook meetings in the app, add your work email in
Settings > Calendar > Accounts > Add Account > Microsoft Exchange, then in the app tap ⋯ > Meetings from Outlook.
