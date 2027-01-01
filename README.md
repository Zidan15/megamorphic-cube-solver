<div align="center">

<img src="web/icons/Icon-192.png" width="88" alt="">

# Mastermorphix Solver

Scan the puzzle with your camera and follow the turns until it is solved.<br>
You don't need to know how to solve a cube.

<a href="https://zidan15.github.io/megamorphic-cube-solver/"><img src="docs/images/button-open.webp" height="44" alt="Open it in the browser"></a>
&nbsp;
<a href="https://github.com/Zidan15/megamorphic-cube-solver/releases/latest"><img src="docs/images/button-android.webp" height="44" alt="Android app"></a>
&nbsp;
<a href="https://zidan15.github.io/megamorphic-cube-solver/how-to-solve-a-mastermorphix/"><img src="docs/images/button-guide.webp" height="44" alt="3D guide"></a>

<br>

<img src="docs/images/screens.webp" width="800" alt="Four screens of the app: the start, one turn with an arrow, setting pieces by hand in 3D, and the guide">

</div>

<br>

Mastermorphix Solver is a free app for one puzzle: a 3x3 cube in the shape of a rounded
pyramid with four colours. The puzzle is also called Master Pyramorphix. Before version 1.8.0
the app was called Megamorphic Cube Solver.

If you would rather solve it yourself, tap "How to solve it" in the app, or read
[How to solve a Mastermorphix](https://zidan15.github.io/megamorphic-cube-solver/how-to-solve-a-mastermorphix/)
on the website. Both show every turn on a 3D puzzle, and what to do when two pieces look swapped.

## Get it

- **Browser**, on any phone or computer: [open the solver](https://zidan15.github.io/megamorphic-cube-solver/).
  Nothing to install. You take the photos with your normal camera app.
- **Android**: download `cube-solver-android.apk` from
  [Releases](https://github.com/Zidan15/megamorphic-cube-solver/releases/latest) and open it.
  Android asks once if your browser may install apps.
- **iPhone**: use the browser version. In Safari, tap Share, then "Add to Home Screen", and it
  opens like an app.

<details>
<summary>Installing the real iPhone app (most people don't need this)</summary>

There is no App Store version, so you install the file yourself. You need a computer, a cable and
an Apple ID. The one you already use on your iPhone works, and it costs nothing.

1. On the computer, install [Sideloadly](https://sideloadly.io) and download
   `cube-solver-iphone.ipa` from the Releases page.
2. Connect the iPhone, drag the file into Sideloadly, enter your Apple ID and press Start.
3. On the iPhone, open Settings > General > VPN & Device Management and trust your Apple ID.
   On iOS 16 or newer, also switch on Settings > Privacy & Security > Developer Mode.

With a free Apple ID, Apple lets the app run for 7 days. After that, do step 2 again.

</details>

## What it does

1. Scan it. You take one photo of each of the 6 two-colour diamonds. On Android the
   photo takes itself when the diamond is in the outline, and you can also import
   photos. After each photo you compare what the app saw with your puzzle.
2. Check the result. Turn the 3D model and tap any piece that is different. The app
   tells you when a puzzle cannot exist and which pieces to look at.
3. Solve it. Each step shows the side to turn, an arrow and a plain sentence.

No puzzle at hand? Tap "See an example solve" on the first screen. The guide in the app works
without internet, and it shows your puzzle's own colours.

The app names the pieces like this: 4 tips (the pointy corners), 6 two-colour
diamonds, 4 face centres (small triangles) and 12 wedges around those. Every
turn spins around a diamond.

Everything runs on your device. There is no account, and your photos stay with you.

## Which puzzles work

The stickerless 4-colour Mastermorphix: yellow, red, blue and green. It is sold
in two mirror-image colourings, and the app asks which one you have. Other colour
sets are not supported. If two of the colours look alike to you, switch on
"Letters on the colours" in Settings.

The smaller Pyramorphix (2x2), the bigger Megamorphix (4x4) and the Pyraminx are
different puzzles. The app does not solve those.

## For a good scan

- Use bright, even light and avoid strong reflections.
- Fill most of the outline with the puzzle.
- The colours are tuned to the common glossy version: yellow, pinkish red, light
  blue and lime green. Darker shades can be read wrongly, so check the result.

## Where it runs

| | State |
|---|---|
| Android 7.0 or newer | Works, tested on a real phone |
| Web browser | Works with photos instead of the live camera |
| iPhone and iPad app | Runs in the iPhone simulator. Not tried on a real iPhone yet |

## Build it

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.41 or newer.

```sh
flutter pub get
flutter test
flutter build apk --release   # Android
flutter build web --release   # web, output in build/web
flutter build ios             # iPhone, needs a Mac with Xcode
```

To open the web build, serve it: `python -m http.server 8000 --directory build/web`,
then go to http://localhost:8000. Opening `index.html` directly does not work.

Without `android/key.properties` (`storeFile`, `storePassword`, `keyAlias`,
`keyPassword`) the Android release is signed with your local debug key. That is
fine for your own phone, not for sharing.

A tag such as `v1.8.0` publishes the Android and iPhone files and the website. Changes
in `web/` on `main` publish the website alone.

## How it works

- `lib/scanner/` finds the puzzle in a photo, reads the colours and lines up a 3D
  model with the picture.
- `lib/engine/` holds the puzzle and a Kociemba-style two-phase search that solves
  what you can see on a Mastermorphix, including how the diamonds are turned.
- `lib/visualizer/` draws the puzzle with `CustomPainter`, with no 3D library.
- `lib/editor/` and `lib/solve/` are the "set up pieces" and "solve" screens.
- `web/how-to-solve-a-mastermorphix/` is the guide: plain HTML, CSS and JavaScript.
- `lib/guide/` shows the same guide in the app. It reads the words and the turns from that
  web page. The tests solve mixed-up puzzles by following only what the page says.

In code, moves use the usual cube letters: `U R F D L B`, `'` for
counter-clockwise and `2` for a half turn. `M E S` are the slices in the middle.

## Licence

[MIT](LICENSE). The font of the guide, Readex Pro, has its own
[open licence](web/how-to-solve-a-mastermorphix/readex-pro-license.txt).
