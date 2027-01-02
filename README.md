<img src="Support/demo.webp" width="480" alt="A quarter ring of app icons opens in the corner of the screen, then rolls out into a donut with two rings.">

# <img src="Support/icon.png" width="40" align="absmiddle" alt=""> DonutDock

Swaps the Dock for a donut in the corner of your screen.

<a href="https://www.producthunt.com/products/donutdock?embed=true&amp;utm_source=badge-featured&amp;utm_medium=badge&amp;utm_campaign=badge-donutdock" target="_blank" rel="noopener noreferrer"><img alt="DonutDock - Turn the macOS Dock into a ring of apps in any corner | Product Hunt" width="250" height="54" src="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1388210&amp;theme=dark&amp;t=1798495661497"></a>

- Point at the bottom-left corner for a quarter ring with the apps you use most and the ones that are open
- Click the arrow and it rolls out into the full donut: your whole Dock, one ring inside another. Or move out of the arrow's circle and back into the corner. You can turn that off in the settings
- Click Downloads and the latest files take the place of the apps. Open one, drag it out, or right-click it to copy it. Scroll for older ones, and click the X to go back to the apps
- Quick actions around the arrow, with your favorite four in the corner and all of them in the whole donut: Downloads, Spotlight, System Settings, Apps, Screenshot, Mission Control, Show Desktop, Dark Mode, AirDrop and Lock Screen
- Click DonutDock's own icon in it to pick another corner, or to give it a keyboard shortcut
- Badges, such as the number of unread messages, show on the icons
- Right-click an app to pick one of its windows or recent files, see all its windows side by side, hide it or quit it
- Windows get the space the Dock used to take, and fly to your corner when you minimize them
- Liquid Glass on macOS 26 and later, frosted glass before that
- Speaks English, Chinese (Simplified and Traditional), Japanese, Korean, Russian, German, French, Spanish, Brazilian Portuguese, Italian, Turkish and Arabic
- Updates itself from GitHub Releases when you click **Update and Relaunch**

Quit it and the Dock is back, just as it was.

## Install

Needs macOS 15 or later. With [Homebrew](https://brew.sh):

```
brew install --cask mahdi-salmanzade/tap/donutdock
```

Or download the zip from [Releases](https://github.com/mahdi-salmanzade/DonutDock/releases), unzip it and move DonutDock to Applications.

Or build it yourself with Xcode 27.3 or later:

```
git clone https://github.com/mahdi-salmanzade/DonutDock
cd DonutDock
./build.sh --install
```

<a name="full-height-windows-window-lists-recent-files-and-spotlight"></a>

### Window resizing, window lists, recent files and Spotlight

DonutDock may only resize the windows of other apps, list an app's windows and recent files when you right-click it, or open Spotlight, if you allow it in System Settings. Right-click any open app in the donut and choose **Allow Window List…**, or click the Spotlight button. That opens the right page, with a panel next to it that takes you through it step by step and goes away once DonutDock is allowed.

If you'd rather find your own way, it's under Privacy & Security:

- **macOS 27.3 and later:** open **System & App Protection Override**, click **+** at the bottom of the list, then **Choose App…**, and pick DonutDock. The list itself doesn't take apps you drag there anymore. With **Choose Apps** you pick which apps it may do that with. Set those to **Always**. With **Override System Protections** it's every app.
- **macOS 27.0 to 27.2:** turn on DonutDock under **Device Control and Data Access**.
- **macOS 15 and 26:** turn on DonutDock under **Accessibility**.

macOS warns that an app you allow this could see and do far more than that, and it's right: there's no smaller permission for this. DonutDock uses it for those things and to have the Dock open the Trash, and for nothing else. Without it, only those things are missing. The Trash still opens.

## Good to know

- The Dock can't be turned off, so DonutDock hides it, with macOS's own auto-hide and a delay so long that it never shows up. Only Mission Control and App Exposé still bring it out, so DonutDock makes it tiny while they're open and puts it away again. All you may see is a thin line at the edge of the screen for a moment. If the corner you picked already does something, such as putting the display to sleep, that's paused too. Both go back to how they were when you quit.
- To have the donut instead of the Dock after a restart too, turn on **Open at login** in the settings.
- If DonutDock ever crashes, the Dock stays hidden. Open DonutDock and quit it to get it back. If you've already deleted it, run `defaults write com.apple.dock autohide -bool false; defaults delete com.apple.dock autohide-delay; killall Dock` in Terminal.
- Windows in other Spaces get their full height when you go there. When you quit, only the ones in the Space you're in make room for the Dock again.
- Terminal makes its windows a whole number of text lines tall, so a thin strip may stay free below them. That isn't the Dock's space. To get rid of it, turn on **Smooth resize** in Terminal's settings, under Profiles → Window, and open a new window.
- The donut shows what's in your Dock. To add, remove or rearrange apps, turn off **Hide the Dock** in the settings for a moment.
- A ring holds 14 items, or 12 on 13- and 14-inch Macs.
- Badges come from the apps that are open. Some apps, such as Messages, leave theirs to Notification Center, and those may be missing. One that you've turned off in System Settings may show up anyway. To get rid of it, right-click the app and choose **Hide Badge**.
- When the Dock is back, it only shows an app's badge again once the app changes it. That's how macOS starts the Dock.
- Minimized windows are in the list you get when you right-click an app, marked with a ◆.
- When you minimize a window, macOS sends it to the Dock. That's why the hidden Dock moves to your corner's side of the screen. It can't get right into a corner, so windows end up just above a bottom one, but well below a top one. System Settings may show the Dock's new position and size, too. Both go back when you quit, or when you show the Dock with ⌥⌘D.
- The Dock doesn't move if Stage Manager's row of windows or the app switcher would have to move with it. That's the case if Stage Manager is on and your corner is on the left, or if you have another display further out on that side than your main one.
- macOS doesn't let apps open the Trash the way they open other folders. If you've allowed DonutDock to use every app, it asks the Dock. Otherwise it asks the Finder. Only the Finder can empty it, and it asks whether you're sure, unless you've turned that off in its settings. The first time DonutDock asks the Finder for something, macOS has you confirm it.
- Recent files and projects come from the app's own **File → Open Recent** menu. So they only show while the app is open, and only if it has that menu.
- **Show All Windows** is a view of macOS's own, so the Dock shows up in it until you've picked a window.
- Any folder in your Dock opens in the donut like Downloads does, sorted the way you've set it there. The first time you open Downloads, Documents or the Desktop, macOS asks whether DonutDock may look inside. For Downloads you can also allow it ahead of time in DonutDock's settings. If you say no, clicking the folder opens it in the Finder instead. You can change that in System Settings, under Privacy & Security → Files & Folders.
- macOS has no way for apps to open Spotlight, so DonutDock presses your shortcut for it. If you've turned that shortcut off, it's turned on for a moment.
- You can't drop files on an app or a folder.
- On macOS 26 and later, the donut's glass takes a few hundred megabytes of memory while it's open. They're given back when it closes.
- Which apps you use most is worked out on your Mac, and stays there.
- The donut's glass is as clear or as tinted as you've set Liquid Glass in System Settings.
- With **Reduce Motion** on, the donut fades instead of moving. To have that in DonutDock only, turn off **Animations** in its settings.
- It's in the language of your Mac. To have it in another one, add DonutDock in System Settings, under General → Language & Region → Applications.
- It asks GitHub for the latest version when it opens and once a day. Nothing about you is sent, and nothing is installed until you click. Updates must be signed by the same developer or they're refused.

## Development

`swift test` runs the tests and `./build.sh` makes `build/DonutDock.app`. `./build.sh --release` makes the signed zip for Releases.

The texts are in [`Support/Languages`](Support/Languages), with the English on the left and the translation on the right. If something reads oddly in your language, that's the place to fix it. To add a language, copy `en.lproj`, name it after the language and translate the right side. Names of things in macOS should be the ones that macOS itself uses. When you add a text to the app, add it to every language too, or it shows up in English. `swift test` checks that no language misses any.

To publish an update, raise both versions in `Support/Info.plist`, run `NOTARY_PROFILE=<profile> ./build.sh --release` and attach `build/DonutDock-<version>.zip` to a GitHub release tagged `v<version>`. The app looks for exactly that tag and file name, and skips drafts and pre-releases. Then put the new `version` and `sha256` in the [Homebrew cask](https://github.com/mahdi-salmanzade/homebrew-tap/blob/main/Casks/donutdock.rb): `shasum -a 256 build/DonutDock-<version>.zip` prints the second one.

## Licence

DonutDock is licensed under the [GPL-3.0](LICENSE).
