# LuminaCam

Native portrait camera for iPhone (iOS 17+). Tap **AI 构图** to analyze the wide frame, then the camera ramps to the suggested crop, shows a framing tip, and tracks dual alignment rings from device motion. After the rings lock, capture finishes on device with Romy or Nick and opens a before/after review. With an empty API key, analysis stays offline and never uploads a photo. Tap-to-focus, a self-timer, a thirds grid, and film previews remain available. The selected film and photographer, and the latest original plus finished photo, persist across launches.

## Build and test

Use Xcode 15+ (Swift 5.9+) and XcodeGen. No external Swift packages are required.

```sh
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate
open LuminaCam.xcodeproj
```

Edit `project.yml` instead of the generated project or Info.plist. Regenerate after adding files. Select the LuminaCam scheme and run on an iPhone simulator. For command-line tests, substitute an available iPhone name from `xcrun simctl list devices available`:

```sh
xcodebuild test -project LuminaCam.xcodeproj -scheme LuminaCam \
  -destination 'platform=iOS Simulator,name=iPhone 27.2'
./scripts/build_unsigned_ipa.sh
```

`build/LuminaCam-unsigned.ipa` is an **unsigned** Release build for physical devices. It requires signing before installation. To run directly from Xcode, choose your development team and an available bundle ID.

## Camera and color

- The simulator starts on the full 0.5× sample and emits frames at 30 Hz. Zoom crops around the image center and mock flash lifts capture exposure. Tap focus shows the reticle; only a physical device can change optical focus.
- On iPhone, the rear camera starts at 1×. Available 0.5/1/2/5× steps depend on the device. The first virtual switch-over factor maps to 1×. Intermediate stops can use digital zoom, and AVFoundation selects the lens based on hardware and scene conditions.
- Both sources use the same 60 Hz Metal view, rendering on new input or look changes. A Core Image bitmap fallback handles systems without a Metal device. The display target is not a guarantee of camera frame rate.
- Natural, Kodak Gold, Fuji Classic and CCD Cool use built-in RGB cubes. To override a look, add `natural.cube`, `kodak_gold.cube`, `fuji_classic.cube` or `ccd_cool.cube` under `LuminaCam/Resources/` and regenerate. Use a unit input domain, a 3D size of 2–128 and red-fastest RGB rows.
- Pinch the viewfinder for continuous zoom within the supported 0.5–5× range, or tap a zoom stop. Film thumbnails sample the current ungraded view up to four times per second. Collapsing the strip suspends thumbnail rendering.
- Press the shutter again to cancel a timer. Leaving the active app also cancels a pending countdown.
- Settings can switch the viewfinder between 3:4, 1:1 and 4:5. Preview, composition, capture and tap-to-focus all use the selected crop.
- Settings stores the OpenAI-compatible HTTPS base URL and model in `UserDefaults`. The API key is stored in the Keychain and migrated out of any leftover `UserDefaults` value. The default endpoint is Gemini's compatible path with `gemini-helium`. Helium requests ask for minimal thinking so a scan stays short. An empty key, or **强制离线模拟**, uses a fixed sample after 400 ms. The landscape sample returns a Nick / Kodak Gold suggestion; the portrait sample returns Romy / CCD Cool. Online analysis sends one JPEG with a long edge of 768 px and quality 0.72. Canceling composition restores the previous zoom and film look. Changing zoom after a suggestion leaves the rings and restores an auto-applied look, unless the film or photographer was changed by hand. Scene tags such as `coastal_village` are shown in Chinese on the framing tip.
- After a suggestion, the finder draws the recommended crop for the current zoom. Dual rings track remaining yaw and pitch from Core Motion, and a caption shows the remaining direction. They turn green after the error stays under 1.5° for 300 ms. Optional auto-shutter fires once at that lock. The simulator shows **风光** / **人像** sample switches and a collapsible pose HUD with yaw/pitch sliders and **模拟对齐**, which eases the rings together over 1.2 seconds.
- Compact layout uses the selected 3:4, 1:1 or 4:5 finder height, so a square or 4:5 crop still leaves room for the shutter row.
- Romy lifts the subject and cools the background for a CCD flash look; Nick adds local contrast, highlight recovery and a light vignette. The finder and film thumbnails preview the selected photographer look, and capture finishes the same look on device. The review sheet names the finished look, wipes between the original frame and the finished photo, saves the result to Photos, and offers **再拍一张**. Relaunching restores the latest thumbnail without opening review automatically.
- The simulator landscape scene uses a [coastal village photograph](https://images.unsplash.com/photo-1516483638261-f4dbaf036963). The portrait scene uses a [close portrait photograph](https://images.unsplash.com/photo-1507003211169-0a1dd7228f2d). Both are cropped under the [Unsplash License](https://unsplash.com/license). No network connection is required for the bundled scenes or offline composition.
