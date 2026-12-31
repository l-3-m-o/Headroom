# Headroom

A small Mac app that shows what's using space on your Apple Vision Pro, and removes apps over Wi-Fi.

<p align="center">
  <img src="docs/screenshot.jpg" width="560" alt="Headroom showing free space, battery level and charging speed, a storage bar, and a list of apps sorted by size with one selected for removal">
  <br><em>Shown with sample data</em>
</p>

> [!WARNING]
> **No warranty. Use at your own risk.**
> Headroom permanently deletes apps and everything they have stored on the headset, including saved games.
> Deleted data can't be recovered by Headroom. Check that you have backups, and that you can reinstall an app,
> before you remove it. See [Disclaimer](#disclaimer).

## What it does

- Shows free space, and how it's split between Developer apps (installed from a Mac, such as with Xcode), App Store
  apps and Apple's own apps
- Shows the headset's battery level and, while it's charging, the charging speed, the charger's power and roughly how
  long until it's full
- Lists apps by size, with search and filters, and flags apps installed twice
- Removes the apps you choose, after asking you to confirm

It can't install App Store apps, or offload an app while keeping its data.

## What you need

- macOS 14 or later, with Xcode installed and opened at least once
- An Apple Vision Pro with Developer Mode on, paired with your Mac in Xcode
  (**Window > Devices and Simulators**)
- Both on the same Wi-Fi, with the headset awake

## Download it

For Macs with Apple silicon (M1 or later):

1. Download the zip from the [latest release](https://github.com/l-3-m-o/Headroom/releases/latest), unzip it, and move
   Headroom to your Applications folder.
2. Open Headroom. macOS will block it, because it isn't signed with an Apple developer certificate or checked by Apple.
   Close the message.
3. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** next to Headroom.

You only need to do this once per version. If you'd rather not bypass that check, build it yourself instead.

## Build it

To build it from source:

```bash
./build.sh
```

This creates `Headroom.app`. To try it with a pretend headset first:

```bash
open -n --env HEADROOM_DEMO=1 Headroom.app
```

Run the tests with `swift test`.

## How it works

Listing apps, icons and removal use Apple's `devicectl`, which comes with Xcode.

Sizes, free space and battery details use [pymobiledevice3](https://github.com/doronz88/pymobiledevice3), an unofficial open-source
tool. When you click **Set Up**, Headroom downloads it and the few packages it needs from PyPI. Versions are pinned and
every file is checked against a known hash.

Everything Headroom saves is in `~/Library/Application Support/Headroom`: the size reader, app icons and the last sizes.
Delete that folder to reset it. Headroom has no analytics and doesn't send your app list anywhere.

## Known limits

- Tested on one Apple Vision Pro, running visionOS 27.3.1, with Xcode 27.3. Other versions may not work.
- Size and battery readings rely on unofficial methods, and a visionOS or macOS update could break them.
- The charging time left is a rough estimate. It can be too short, especially with a fast charger, because charging
  slows down as the battery fills.
- Reading sizes briefly interrupts Xcode's own connection to the headset. It recovers by itself, usually within a minute.

## Disclaimer

Headroom is provided "as is", without warranty of any kind, express or implied, including the implied warranties of
merchantability and fitness for a particular purpose. To the extent permitted by law, the authors and contributors are
not liable for any damages arising from its use, including lost data, lost purchases, or problems with your headset or
Mac. You are responsible for what you choose to remove. No support or updates are promised. Sections 15 to 17 of the
[licence](LICENSE) give the full terms.

Headroom is an independent project. It is not affiliated with, endorsed by or supported by Apple, or by the makers of
pymobiledevice3 or any app it lists. Apple Vision Pro, visionOS, macOS and Xcode are trademarks of Apple Inc.

## Licence

[GNU General Public License v3.0 or later](LICENSE).
