# Releasing on the Mac App Store

Timelapse Studio is free with an optional tip jar. The Xcode project is generated from `project.yml`, so the Swift package stays the source of truth.

## Build in Xcode

```sh
brew install xcodegen      # once
scripts/xcode.sh --open    # makes the app icon catalog and TimelapseStudio.xcodeproj
```

The `.xcodeproj` and `App/Generated/` are not committed; run `scripts/xcode.sh` again after adding or removing files. Settings live at the top of `project.yml`:

- `APP_BUNDLE_ID` (`com.pedrocolon.timelapsestudio`): change it here only, then update the product ids in `App/TipJar.storekit`.
- `DEVELOPMENT_TEAM` (`7LH226MQY4`), and `APP_GROUP` (`7LH226MQY4.timelapsestudio`), shared by the app and `timelapse-mcp`.
- `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`: raise the build number for every upload.

Running the **TimelapseStudio** scheme from Xcode uses `App/TipJar.storekit`, so the tip jar can be tried without App Store Connect (Debug › StoreKit › Manage Transactions shows the purchases). A check without signing: `xcodebuild -project TimelapseStudio.xcodeproj -scheme TimelapseStudio CODE_SIGNING_ALLOWED=NO build`.

`scripts/build-app.sh` still makes the unsandboxed build for your own Mac.

## The App Sandbox

The App Store build is sandboxed (`App/TimelapseStudio.entitlements`):

- Photo folders are opened from the Open panel, drag and drop, or the Dock, and reopened later through security-scoped bookmarks.
- Videos go to `~/Movies/Timelapse Studio` (Movies folder entitlement) or a folder chosen in the Export window, which is also remembered with a bookmark.
- When an assistant asks to open a folder the app hasn't been given, the app shows an Open panel already in that folder; one click on Allow grants it. Assistants can only export to the folders above.
- `timelapse-mcp` is sandboxed too and reaches the app through a socket in the App Group folder (`~/Library/Group Containers/7LH226MQY4.timelapsestudio`).

The sandboxed app keeps its projects in its own container, so projects made with the unsandboxed build don't appear in it.

## Steps only you can do

1. **Identifiers.** In [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list), register the App ID `com.pedrocolon.timelapsestudio` (explicit). The team-prefixed App Group needs no registration on macOS. If Xcode asks, also register `com.pedrocolon.timelapsestudio.mcp` for the helper.
2. **App record.** In [App Store Connect](https://appstoreconnect.apple.com), My Apps › + › New App: platform macOS, name "Timelapse Studio", primary language English (U.S.), bundle id above, SKU `timelapsestudio`. Price: Free. Category: Photo & Video (secondary: Productivity).
3. **Tips.** In the app's Monetization › In-App Purchases, add three **Consumable** products. Each needs a display name, a description, a price, and a review screenshot of the Support window.

   | Product ID | Reference name | Display name | Price |
   | --- | --- | --- | --- |
   | `com.pedrocolon.timelapsestudio.tip.small` | Small coffee | Small coffee | $1.99 |
   | `com.pedrocolon.timelapsestudio.tip.large` | Big coffee | Big coffee | $4.99 |
   | `com.pedrocolon.timelapsestudio.tip.cake` | Coffee and cake | Coffee and cake | $9.99 |

   Submit them with the first version of the app (they appear on the version page under In-App Purchases).
4. **Agreements.** Accept the Paid Apps agreement and fill in banking and tax under Business; tips can't be sold without it.
5. **App Privacy.** Choose "Data Not Collected". Privacy policy URL: a short page such as the README section below, since the app has no server and no analytics.
6. **Archive and upload.** In Xcode choose Product › Archive (scheme TimelapseStudio, any Mac). In the Organizer, Validate App, then Distribute App › App Store Connect › Upload, with automatic signing.
7. **TestFlight.** When the build has processed, add yourself under TestFlight › Internal Testing, install it with the TestFlight app, and buy a tip in the sandbox.
8. **Submit.** Add screenshots, the text below, and review notes, then Add for Review.

## Store listing drafts

**Subtitle** (30 characters): Photos to smooth timelapses

**Promotional text:** Turn a folder of Lightroom exports into a flicker-free timelapse in minutes.

**Description:**

> Timelapse Studio turns a folder of photos into a smooth timelapse video. It is built for photos edited in Lightroom and exported to a folder.
>
> • Deflicker: evens out the small exposure jumps between photos while keeping real changes in light, such as a sunset.
> • Exposure ramps: set keyframes and the app blends exposure and white balance between them.
> • Slow pan and zoom: add gentle movement, at up to 8K.
> • Sequence checks: finds missing, duplicate and damaged photos before you export.
> • Fast export: HEVC 10-bit, H.264, ProRes 422 HQ and ProRes 4444 with Apple's hardware encoders.
> • Before and after: compare any frame with the original photo.
> • AI assistants: Claude and other MCP assistants can open folders, check for flicker and export, and every change can be undone.
>
> Your photos are never changed, and nothing leaves your Mac. Timelapse Studio is free with every feature included. If you like it, you can leave a tip.

**Keywords** (100 characters; avoid other companies' trademarks such as Lightroom here): timelapse,time-lapse,deflicker,holy grail,interval,sunset,photo,video,prores,hevc,astro,hyperlapse

**Screenshots** (2880×1800 or 1440×900): the editor on a sunset sequence with the timeline visible; the deflicker chart before and after; the exposure ramp keyframes; the export sheet with format cards; the start screen with recent projects.

**Review notes:** The app needs a folder of photos to show anything; attach a zip of 30 small JPEGs or explain that any folder of JPEGs works. Tips are consumable and unlock nothing. The optional `Contents/Helpers/timelapse-mcp` tool is started by AI assistants the user sets up in Settings; it is sandboxed and only talks to the app through the App Group folder.

**Support URL:** https://github.com/pedrocolon93/timelapse-studio/issues (make the repository public first).
