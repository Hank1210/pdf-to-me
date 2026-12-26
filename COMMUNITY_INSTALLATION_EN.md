# Installing PDF to me Community

[Deutsche Fassung](COMMUNITY_INSTALLATION.md)

PDF to me is free and only available as a community build. It is ad hoc signed and not notarized by Apple, so macOS
shows a security warning the first time you open it.

Requirements: a Mac with macOS 14 or later, with Apple silicon or Intel.

## Check the download

1. From the same [GitHub release](https://github.com/Hank1210/pdf-to-me/releases), download the zip file
   `PDF-to-me-<version>-Community-macOS.zip` and the `.sha256` file with the same name.
2. Open Terminal, go to the download folder and check the archive, for example for 1.3.0:

   ```sh
   cd ~/Downloads
   shasum -a 256 -c PDF-to-me-1.3.0-Community-macOS.zip.sha256
   ```

3. Terminal must report `OK`. Do not install the app if the check fails.

## Install

1. Unpack the zip file.
2. Drag "PDF to me" into the Applications folder.
3. Double-click the app. macOS blocks it the first time; the next section shows what to do.

## If macOS does not open the app

The first time you open the app, macOS usually shows this message:

> Apple could not verify "PDF to me" is free of malware that may harm your Mac or compromise your privacy.

This does not mean that malware was found. Apple has not checked the app because it is not notarized. To open it anyway:

1. Click "Done" in the message, not "Move to Trash".
2. Open System Settings → Privacy & Security and scroll down to "Security".
3. Next to the note about "PDF to me", click "Open Anyway" and confirm with your password or Touch ID.
4. If the message appears again, click "Open Anyway" there.

On macOS 14 there is a shorter way: in Applications, Control-click "PDF to me", choose "Open" and confirm with "Open"
again.

Only allow the app if you downloaded it from the project's GitHub page and the checksum matches.

## First start

The app needs no setup, no account and no permissions. It shows a start window: drop a PDF on it, click
"Open File…" or choose a recently used file.

## Update

There is no automatic updater. New versions are published on GitHub Releases.

1. Save your work and quit PDF to me with ⌘Q.
2. Check and unpack the new version as described above.
3. Drag "PDF to me" into Applications and replace the old app.
4. macOS may ask you to allow the app again as described under "If macOS does not open the app", because every community build has a new
   signature.

The app's data is kept, including the backup of unsaved work.

## Uninstall

1. Quit PDF to me and move the app from Applications to the Trash.
2. To remove the app's data as well, delete these folders:
   - `~/Library/Application Support/PDF to me`
   - `~/Library/Logs/PDF-to-me`

Your PDFs are not affected.

## Build it yourself

Instead of downloading the community build, you can build the app from source. See
[Building from source](README.md#building-from-source) in the README.
