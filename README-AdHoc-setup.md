# PSO Timesheet for your team's iPhones and iPads (Ad Hoc): setup guide for Niv

This makes one app file (IPA) that installs on up to **100 iPhones and 100 iPads** that you register,
and keeps working for **a year**. No Mac, no Apple review. You do everything from a Windows PC browser.
Claude has already set up the cloud build: it starts by itself once you finish Part 5.

**How it works, in one line:** you register each person's device ID with Apple, Apple gives you a
"profile" listing those devices, GitHub's cloud Mac signs the app with it, and only those devices can open the app.

> **Important:** a device has to be registered **before** the build. Someone added later needs
> a new build (Part 6). Plan to collect all device IDs first.

---

## Part 1. Join the Apple Developer Program (once, 99 USD a year)

1. On the PC, open **developer.apple.com/programs/enroll** and sign in with the Apple ID you want to own the app
   (two-factor sign-in must be on for that Apple ID).
2. Choose **Individual** (fastest, shows your name as the developer) or **Organization**
   (shows the company name; needs the company's D-U-N-S number and can take a week or more).
   For an internal timesheet app, Individual is fine.
3. Pay the fee. Wait for the email that says your membership is active (often within a day or two).
4. Open **developer.apple.com/account**, scroll to **Membership details**, and write down the **Team ID**
   (10 letters and numbers, for example `AB12CD34EF`).

## Part 2. Make the signing certificate on Windows (once a year)

You need a small free tool called OpenSSL. The easiest way to get it is **Git for Windows**.

1. Download and install **Git for Windows** from **git-scm.com** (keep all the default choices).
2. Make a folder `C:\psocert`. Open it, right-click inside it, and choose **Open Git Bash here**
   (on Windows 11: **Show more options > Open Git Bash here**).
3. Copy this line into the Git Bash window, change the email and name to yours, and press Enter:

   ```
   openssl req -new -newkey rsa:2048 -nodes -keyout distribution.key -out distribution.csr -subj "/emailAddress=you@company.com/CN=Your Name/C=SA"
   ```

   Two files appear in `C:\psocert`: `distribution.key` (keep it secret, never send it to anyone) and `distribution.csr`.
4. In the browser, open **developer.apple.com/account/resources/certificates** > **+** >
   **Apple Distribution** > Continue > **Choose File** > pick `distribution.csr` > Continue > **Download**.
   Save the downloaded `distribution.cer` into `C:\psocert`.
5. Back in Git Bash, run these two lines one after the other. The second asks you to make a password:
   choose one, type it twice (nothing shows while typing), and write it down.

   ```
   openssl x509 -inform DER -in distribution.cer -out distribution.pem
   openssl pkcs12 -export -legacy -inkey distribution.key -in distribution.pem -out distribution.p12
   ```

   If the second line says `-legacy` is unknown, run it again without `-legacy`.
   You now have `distribution.p12`, the signing certificate.

## Part 3. Register the app's name with Apple (once)

1. Open **developer.apple.com/account/resources/identifiers** > **+** > **App IDs** > Continue > **App** > Continue.
2. Description: `PSO Timesheet`. Bundle ID: choose **Explicit** and type `app.psotime.timesheet`.
   (If Apple says it's taken, use something like `com.yourcompany.psotimesheet` and add it as the
   `IOS_BUNDLE_ID` secret in Part 5.)
3. Leave the capabilities as they are. Click **Continue** > **Register**.

## Part 4. Register the devices and make the profile

**Collect device IDs.** Send each person the user guide (*PSOTimesheet-AdHoc-user-guide.md*). They send you
their device ID (UDID), a name, and whether it's an iPhone or iPad. Put them in the file
**PSOTimesheet-devices-template.txt**: open it in Notepad, one device per line, with a **Tab** between the
three columns, for example:

```
Device ID	Device Name	Device Platform
00008110-001A2B3C4D5E6F70	Ali iPhone 15	ios
00008103-000F1E2D3C4B5A69	Sara iPad Air	ios
```

The platform is `ios` for both iPhones and iPads. Save the file.

**Register them all at once:**
1. Open **developer.apple.com/account/resources/devices** > **+** > under **Register Multiple Devices**
   click **Choose File** > pick your file > **Continue**.
2. Check the list Apple shows, then click **Register** (or Submit).
   Apple allows **100 iPhones and 100 iPads per membership year**. Removing a device doesn't free its place
   until the membership renews, so double-check IDs before submitting.

**Make the Ad Hoc profile:**
1. Open **developer.apple.com/account/resources/profiles** > **+** > under Distribution choose **Ad Hoc** > Continue.
2. App ID: pick **PSO Timesheet**. Continue.
3. Certificate: pick the **Apple Distribution** certificate from Part 2. Continue.
4. Devices: tick **Select All**. Continue.
5. Name: `PSO Timesheet Ad Hoc`. Click **Generate**, then **Download**. Save the `.mobileprovision` file into `C:\psocert`.

## Part 5. Give the files to GitHub (once, and again when they change)

1. In Git Bash in `C:\psocert`, run these two lines. They turn the two files into text for GitHub:

   ```
   base64 -w0 distribution.p12 > p12.txt
   base64 -w0 *.mobileprovision > profile.txt
   ```

2. In the browser, open your repository **NivinProjects** on github.com >
   **Settings** > **Secrets and variables** > **Actions** > **New repository secret**. Add these, one at a time:

   | Name | Value |
   |---|---|
   | `IOS_P12_BASE64` | everything in `p12.txt` (open in Notepad, Ctrl+A, Ctrl+C, paste) |
   | `IOS_P12_PASSWORD` | the password you chose in Part 2, step 5 |
   | `IOS_PROFILE_BASE64` | everything in `profile.txt` |
   | `IOS_TEAM_ID` | your Team ID from Part 1 |
   | `IOS_BUNDLE_ID` | only if you didn't use `app.psotime.timesheet` in Part 3 |

   Secrets are hidden: nobody, including people who see the repository, can read them back.
3. Tell Claude the secrets are added. Claude starts the build and sends you **PSOTimesheet-adhoc.ipa**.
   (You can also start it yourself: **Actions** tab > the latest **iPhone build** run > **Re-run all jobs**.)

## Part 6. Adding people later

1. Register their devices (Part 4, *Register them all at once*).
2. Open the **PSO Timesheet Ad Hoc** profile > **Edit** > tick the new devices > **Save** > **Download**.
3. Redo Part 5 for `IOS_PROFILE_BASE64` only (click the secret > **Update secret**), then ask Claude for a new build.
4. Send everyone the new IPA. People already using the app can install it over the old one.

## Once a year

The certificate and the profile last one year. Before they run out, redo Parts 2, 4 (*Make the Ad Hoc profile*)
and 5, then ask Claude for a new build. The app on everyone's devices stops opening when the profile expires.

## Keep safe

Keep `distribution.key`, `distribution.p12` and its password private. Anyone with them can sign apps in your name.
Don't email them or put them in the repository; GitHub secrets are the only place they go.
