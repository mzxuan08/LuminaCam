# AGENTS.md — LuminaCam (iOS Native AI Composition & Film Camera)

## 1. Project Overview
LuminaCam is a lightweight, zero-feed native iOS camera app inspired by Doka Camera.
Core workflow:
1. Live camera viewfinder with real-time 3D LUT film simulation and seamless 0.5x / 1x / 2x / 5x optical zoom switching.
2. Tap "AI 构图" (AI Frame): captures a wide-angle frame -> sends compressed JPEG to an OpenAI-compatible VLM -> receives normalized best crop box, scene tag, and framing tip.
3. Auto-zooms to target focal length and displays dual AR alignment rings driven by `CoreMotion` gyroscope (quaternion delta). When aligned (< 1.5° for 300ms), rings turn green + haptic feedback + optional auto-shutter.
4. Post-capture local "AI Photographer" pipeline (`Romy` CCD flash portrait / `Nick` crisp landscape) using Vision person segmentation + CoreImage/Metal filters (zero cloud image-gen cost).

## 2. Tech Stack & Hard Constraints
- **Platform**: iOS 17.0+, Swift 5.9+, SwiftUI + `@Observable` (Observation framework).
- **Project Generation**: MUST use **XcodeGen** (`project.yml`). NEVER manually edit `*.xcodeproj/project.pbxproj`. If `xcodegen` is missing in the environment, run `brew install xcodegen` before generating the project.
- **No Heavy Third-Party Dependencies**: Prefer native Apple frameworks (`AVFoundation`, `CoreMotion`, `CoreImage`, `MetalKit`, `Vision`, `Photos`, `SwiftUI`). Keep external SPM packages at zero unless strictly justified.
- **No Hardcoded Secrets**: VLM `baseURL`, `apiKey`, and `model` MUST be configurable via an in-app Settings sheet. Store `baseURL` and `model` in `UserDefaults`, and store `apiKey` in the Keychain (with sensible defaults for OpenAI-compatible endpoints like Gemini or Qwen-VL).
- **Info.plist Permissions**: Always configure `NSCameraUsageDescription`, `NSPhotoLibraryAddUsageDescription`, and `NSMotionUsageDescription` in `project.yml`.

## 3. Architecture & Directory Layout
```text
LuminaCam/
├── project.yml
├── scripts/
│   └── build_unsigned_ipa.sh
├── LuminaCam/
│   ├── App/
│   │   ├── LuminaCamApp.swift
│   │   └── AppSettings.swift
│   ├── Core/
│   │   ├── Camera/
│   │   │   ├── CameraServiceProtocol.swift
│   │   │   ├── RealCameraService.swift        # #if !targetEnvironment(simulator)
│   │   │   ├── MockCameraService.swift        # #if targetEnvironment(simulator)
│   │   │   └── ZoomMapper.swift               # Physical 0.5x/1x/2x/5x <-> videoZoomFactor
│   │   ├── Motion/
│   │   │   ├── MotionServiceProtocol.swift
│   │   │   ├── RealMotionService.swift        # CoreMotion CMAttitude quaternion
│   │   │   └── MockMotionService.swift        # Interactive debug sliders + auto-align test
│   │   ├── Math/
│   │   │   ├── FramingMath.swift              # Pinhole FOV, aspect clamp, ΔYaw/ΔPitch, EMA filter
│   │   │   └── QuaternionUtils.swift
│   │   ├── VLM/
│   │   │   ├── VLMCompositionClient.swift     # OpenAI-compatible Vision API + strict JSON parser
│   │   │   └── CompositionModels.swift
│   │   └── Rendering/
│   │       ├── LUTLoader.swift                # .cube parser + procedural fallback film LUTs
│   │       ├── LiveFilterRenderer.swift       # MTKView + CIContext Metal rendering
│   │       └── PostProcessPipeline.swift      # Vision person mask + CCD flash / landscape look
│   ├── Features/
│   │   ├── Camera/
│   │   │   ├── CameraView.swift
│   │   │   ├── CameraViewModel.swift
│   │   │   ├── ARAlignmentOverlay.swift       # Dual rings + level indicator + tip banner
│   │   │   └── PhotographerPickerBar.swift    # Romy / Nick / Film presets
│   │   ├── Review/
│   │   │   └── PhotoReviewSheet.swift         # Before/After slider + Save to Photos
│   │   └── Settings/
│   │       └── SettingsSheet.swift            # API config + Mock mode toggles
│   └── Resources/
│       └── Assets.xcassets
└── LuminaCamTests/
    ├── FramingMathTests.swift
    ├── VLMParserTests.swift
    └── LUTLoaderTests.swift

```

## 4. Critical Engineering Specifications

### 4.1 Multi-Camera Zoom Normalization (`ZoomMapper.swift`)

* Prefer `AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)`, falling back to `.builtInDualWideCamera`, then `.builtInWideAngleCamera`.
* **CRITICAL**: On virtual multi-cam devices, `videoZoomFactor == 1.0` corresponds to the ultra-wide lens (0.5x display), and the first value in `virtualDeviceSwitchOverVideoZoomFactors` (typically `2.0`) corresponds to the 1.0x main wide lens.
* Expose a clean `displayZoom` (`0.5`, `1.0`, `2.0`, `5.0`) API and map it via `baseFactor = switchOverFactors.first ?? 1.0` so `videoZoomFactor = displayZoom * baseFactor` (clamped to `[minAvailableVideoZoomFactor, maxAvailableVideoZoomFactor]`).

### 4.2 Composition Math (`FramingMath.swift`)

Given normalized `cropBox = [xmin, ymin, xmax, ymax]` in `[0, 1]` (origin top-left):

1. **Aspect Ratio Clamp**: Enforce current viewfinder aspect ratio (default `3:4` portrait) centered on `(cx, cy)` without exceeding `[0, 1]` bounds.
2. **Target Display Zoom**:
`targetZoom = currentDisplayZoom * (1.0 / max(clampedWidth, clampedHeight))`
Clamp to `[0.5, 5.0]`.
3. **Pinhole Angle Delta** (using active lens horizontal/vertical FOV; default 1x portrait `fovH = 54°`, `fovV = 69°`, 0.5x portrait `fovH = 85°`, `fovV = 104°`):
* `deltaYaw = atan(2.0 * (cx - 0.5) * tan(fovH / 2.0))` (positive = pan right)
* `deltaPitch = atan(2.0 * (0.5 - cy) * tan(fovV / 2.0))` (positive = tilt up)


4. **Quaternion Alignment**:
* On scan start, snapshot reference attitude `q0`.
* Compute `qTarget` by applying `deltaYaw` and `deltaPitch` in camera-local frame to `q0`.
* At 60Hz, compute relative rotation `qErr = qCurr.inverse * qTarget`, extract local `(errYaw, errPitch)`.
* Apply Exponential Moving Average (EMA, `alpha = 0.2`) to screen offset `(dx, dy)` to eliminate hand jitter.
* **Aligned Condition**: `hypot(errYawDeg, errPitchDeg) < 1.5` sustained for `>= 300ms`.



### 4.3 VLM Prompt & JSON Contract (`VLMCompositionClient.swift`)

* Resize captured frame to max long edge `768px`, JPEG quality `0.72`, base64-encoded.
* Request OpenAI-compatible `/chat/completions` with `response_format: { "type": "json_object" }` (and fallback regex extraction if provider wraps JSON in markdown fences).
* System prompt must instruct the VLM to act as a mobile photography director (considering rule of thirds, headroom, avoiding joint cuts in portraits, leading lines) and return ONLY:

```json
{
  "crop_box": [0.18, 0.22, 0.78, 0.82],
  "scene": "portrait_outdoor",
  "recommended_photographer": "romy",
  "recommended_lut": "kodak_gold",
  "tip": "镜头略微向右平移，人物置于右三分线"
}

```

* Provide a built-in **Offline Mock VLM Mode** (enabled by default if `apiKey` is empty) that returns deterministic sample JSON after a 400ms delay so the full UX works immediately on Simulator and fresh installs.

### 4.4 Simulator First-Class Support (Mandatory for Cloud Verification)

* Under `#if targetEnvironment(simulator)`, automatically inject `MockCameraService` and `MockMotionService`.
* `MockCameraService` renders a bundled or procedurally generated high-res sample scene (with distinct subject & horizon lines) at 30fps through the EXACT same `LiveFilterRenderer` Metal pipeline so LUTs and zoom visually work in Simulator.
* `MockMotionService` provides a collapsible debug HUD in Simulator with Yaw/Pitch sliders and a "Simulate Align" button that smoothly animates the rings into alignment over 1.2s.

### 4.5 Local Post-Processing ("AI Photographer" Pipeline)

* **Romy (Portrait CCD Flash)**:
1. Run `VNGeneratePersonSegmentationRequest` (`.accurate`) to obtain person mask.
2. Lift subject exposure (+0.25 EV) & soft skin warmth; slightly dim & cool background (-0.2 EV) to simulate direct CCD flash falloff.
3. Apply subtle highlight bloom/halation (`CIBloom`, radius 8, intensity 0.18) + fine organic film grain (`CIRandomGenerator` blended at low opacity) + active LUT.


* **Nick (Landscape / Street)**:
1. Skip person flash falloff; apply micro-contrast (`CIUnsharpMask`), balanced highlight recovery (`CIHighlightShadowAdjust`), subtle vignette, and active LUT.


* Always retain original image in memory so `PhotoReviewSheet` supports a smooth Before/After split slider.

## 5. Build & Verification Rules for Agents

Before finishing ANY PR, you MUST run and verify:

1. `xcodegen generate` succeeds without warnings.
2. `xcodebuild test -project LuminaCam.xcodeproj -scheme LuminaCam -destination 'platform=iOS Simulator,name=iPhone 16 Pro'` (or latest available iPhone Simulator) compiles and passes all unit tests.
3. `./scripts/build_unsigned_ipa.sh` exits 0 and produces `build/LuminaCam-unsigned.ipa`.
4. Include a concise verification summary in your PR description confirming tests passed and IPA size.
