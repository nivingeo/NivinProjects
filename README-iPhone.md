# PSO Timesheet for iPhone: setup guide

**No Mac and no paid Apple account?** Use **README-iPad-install.md** instead: Claude builds the app file (IPA) in the cloud and you install it from a Windows PC with Sideloadly and your free Apple ID. It works on iPhone and iPad. This guide is the paid TestFlight route.

This gets PSO Timesheet onto your iPhone without a Mac. GitHub builds the app on one of its Macs in the cloud, signs it with your Apple developer account and sends it to TestFlight, Apple's app for installing your own apps. You do everything from a Windows PC browser and your iPhone.

The iPhone app has the same features as Android 1.9.1: sign-in, the week and calendar views, saving to PSOhub in bulk per day or week, customer, project and line ID lists kept on the phone, add line with description and start and end times, meetings from your company Outlook only, evening reminders when the day isn't filed, and hold-to-speak entries with Claude. Nothing is ever submitted for approval from the app.

**Important:** the iPhone code was written without a Mac, so it hasn't been compiled yet. The first cloud build is its first real check. If a step fails, send me the error from GitHub and I'll fix the code.

## What you need

- An iPhone with iOS 17 or later
- An Apple Account with two-factor authentication turned on
- About 99 USD a year for the Apple Developer Program (Apple shows the price in your local currency)
- A free GitHub account
- A computer with a web browser (Windows is fine) for the GitHub and App Store Connect steps

## Step 1: Join the Apple Developer Program (your step, paid)

1. On your iPhone, install the **Apple Developer** app from the App Store, or open https://developer.apple.com/programs/enroll/ in a browser.
2. Sign in with your Apple Account and choose to enroll as an **individual**.
3. Fill in your details, agree to Apple's terms and pay the yearly fee.
4. Wait for Apple's email saying the membership is active. This can take up to 48 hours.

## Step 2: Note your Team ID

1. Go to https://developer.apple.com/account and sign in.
2. Open **Membership details**.
3. Copy the **Team ID** (10 letters and numbers). You'll need it in Step 6.

## Step 3: Register the app's ID

1. At https://developer.apple.com/account, open **Certificates, IDs & Profiles**, then **Identifiers**, then the **+** button.
2. Choose **App IDs**, then **App**, then Continue.
3. Description: `PSO Timesheet`.
4. Bundle ID: choose **Explicit** and type a unique ID such as `com.yourname.psotimesheet` (letters, numbers, dots and hyphens only). Write it down: it's your APP_BUNDLE_ID.
5. Leave the capabilities as they are and tap **Continue**, then **Register**.

## Step 4: Create the app in App Store Connect

This makes a private record for the app. It doesn't publish anything on the App Store.

1. Go to https://appstoreconnect.apple.com, open **Apps**, then the **+** button, then **New App**.
2. Platform: **iOS**. Name: `PSO Timesheet` (if the name is taken, add a word, such as `PSO Timesheet Niv`; only you see it).
3. Primary language: English. Bundle ID: pick the one from Step 3. SKU: anything, such as `psotimesheet1`. User access: Full Access.
4. Tap **Create**.

## Step 5: Make an App Store Connect API key

GitHub uses this key to sign the app and upload it for you.

1. In App Store Connect, open **Users and Access**, then the **Integrations** tab, then **App Store Connect API**.
2. The first time, request access and accept the terms (as the account holder, this is your step).
3. Under **Team Keys**, tap **+** (Generate API Key). Name it `GitHub build`. Access: **Admin** (needed so it can create the signing certificate).
4. Download the key file (`AuthKey_XXXXXXXXXX.p8`). Apple lets you download it only once, so keep it safe and don't share it.
5. Copy the **Key ID** shown next to the key, and the **Issuer ID** shown above the list.

## Step 6: Put the code on GitHub

1. Create a free account at https://github.com/signup if you don't have one.
2. Create a new repository: tap **+** at the top right, then **New repository**. Name: `psotimesheet-ios`. Choose **Private**. Tap **Create repository**.
3. Unzip `PSOTimesheet-iOS-source.zip` on your computer.
4. On the new repository page, tap **uploading an existing file**. Drag everything inside the unzipped folder (the `.github`, `ci` and `PSOTimesheet` folders and the files `project.yml`, `.gitignore` and this guide) into the page, then tap **Commit changes**.
5. Check that the repository now shows a `.github` folder. If it doesn't, tap **Add file**, then **Create new file**, type `.github/workflows/ios.yml` as the name, paste in the contents of that file from the zip, and commit.

## Step 7: Add the secrets

1. In the repository, open **Settings**, then **Secrets and variables**, then **Actions**, then **New repository secret**.
2. Add these five, one at a time:

| Name | Value |
|---|---|
| `ASC_KEY_ID` | The Key ID from Step 5 |
| `ASC_ISSUER_ID` | The Issuer ID from Step 5 |
| `ASC_KEY_P8` | Open the `.p8` file in Notepad and paste everything, including the BEGIN and END lines |
| `TEAM_ID` | The Team ID from Step 2 |
| `APP_BUNDLE_ID` | The bundle ID from Step 3 |

GitHub keeps secrets hidden, and nobody can read them back, including you.

## Step 8: Build and send to TestFlight

1. In the repository, open the **Actions** tab. If GitHub asks, tap the button to turn workflows on.
2. Uploading the code already started a **Check that it builds** run. A green tick means the code compiled. A red cross means it didn't: open the run, open the failed step and send me the lines that contain `error:`.
3. Once the check is green, open **iPhone build** on the left, tap **Run workflow**, keep **Send this build to TestFlight** ticked and tap the green **Run workflow** button.
4. The run takes about 10 to 20 minutes. When it's green, Apple processes the build for another 5 to 30 minutes.

A private repository on GitHub's free plan includes 12 USD of build time a month, which is about 190 minutes on GitHub's Macs. That's enough for roughly 10 builds a month.

## Step 9: Install on your iPhone

1. In App Store Connect, open your app, then **TestFlight**.
2. Under **Internal Testing**, tap **+** to make a group (for example `Me`), add yourself as a tester and add the new build to the group.
3. On your iPhone, install **TestFlight** from the App Store and sign in with the same Apple Account.
4. Open the invitation email on the iPhone, or open TestFlight, and tap **Install** next to PSO Timesheet.

A TestFlight build works for 90 days. Before then, run Step 8 again to get a fresh build.

## Step 10: First use

1. Open PSO Timesheet and sign in with your PSOhub email and password. The password stays in the iPhone's Keychain.
2. The app reads your customers, projects and line IDs from PSOhub on first sign-in and keeps them on the phone.
3. Allow notifications when the app asks, so the evening reminders can show. Allow the microphone and speech recognition the first time you hold the mic button.
4. For meetings, add your work account to the iPhone once: **Settings > Apps > Calendar > Calendar Accounts > Add Account > Microsoft Exchange** (on iOS 17: **Settings > Calendar > Accounts**), type your company email, tap **Sign In**, sign in on Microsoft's page and keep **Calendars** on. Then open **⋯ > Meetings from Outlook** in the app and tap **Allow calendar access**. Only that one work account is read, never personal calendars. The Outlook app for iPhone doesn't share its calendar with other apps, so this Settings step is the way in. If the iPhone can't add the account, your company doesn't allow it.
5. For voice with Claude, open **Settings** in the app and paste your Claude API key from https://console.anthropic.com.

## Evening reminders

By default, at 5, 6 and 7 PM on weekdays, if today's timesheet isn't filed, the iPhone shows a notification that speaks "Your timesheet for today isn't filed yet. Please fill in your timesheet." The voice clip is recorded on the iPhone the first time the app opens and plays as the notification sound. The iPhone vibrates as set in **Settings > Sounds & Haptics**, and stays quiet when it is on silent or in a Focus that hides the app. Change the times, weekends and the voice in the app's **Settings > Daily reminders**. iOS only lets the app set reminders ahead, so open the app at least once every two weeks, and open it after filing on the PSOhub website so it sees that the day is filed.

## Updating the app later

Replace the changed files in the GitHub repository (or let me push them if you connect GitHub), then run Step 8 again. TestFlight offers the update on your iPhone.
