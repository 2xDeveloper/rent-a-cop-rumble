# Rent-A-Cop Rumble

[![build and tests](https://github.com/2xDeveloper/rent-a-cop-rumble/actions/workflows/tests.yml/badge.svg)](https://github.com/2xDeveloper/rent-a-cop-rumble/actions/workflows/tests.yml)

A first-person party game for iPhone. One to four players in the same room work as mall security guards and answer the
calls from a tired radio dispatcher.

![First-person view of a shoplifter running through a store, with the dispatch card at the top right](docs/shoplifter.jpg)

## What it does

- One phone hosts and up to three others join over the local network. There is no server and no account.
- Bots fill the empty guard slots, so one person can play alone.
- There are three maps: a mall with three floors, a supermarket and an airport.
- The dispatcher sends guards to more than 20 kinds of callouts, such as shoplifters, fights, spills, a lost kid and a
  raccoon that steals fries.
- Every guard has a role. The supervisor assigns callouts, the detective is faster at interviews and camera checks, and
  the newbie runs fast and drops things.
- Guards ride scooters and golf carts, and they drive a patrol car in the parking lot.
- At closing time the guards lock every exit, and something is waiting in the parking lot.

| Mall | Supermarket | Airport |
|---|---|---|
| ![Second floor of the mall](docs/mall.jpg) | ![Supermarket aisle with a shopper built from code](docs/supermarket.jpg) | ![Airport check-in hall](docs/airport.jpg) |

The supermarket and airport pictures show an earlier button layout.

## How it works

The host phone runs the whole game 30 times per second and sends snapshots of the world to the other phones 20 times per
second. Each phone moves its own guard right away and blends everybody else between two snapshots.

| Folder | Job |
|---|---|
| [`App/Core`](App/Core) | Data and rules that every phone shares: maps, movement, path finding, network messages |
| [`App/Sim`](App/Sim) | The simulation that only the host runs: people, fights, vehicles, callouts, scoring, bots |
| [`App/Net`](App/Net) | Lobby, connection, prediction and smoothing |
| [`App/View`](App/View), [`App/UI`](App/UI), [`App/Audio`](App/Audio) | SceneKit world, SwiftUI screens, sound |
| [`Tests`](Tests) | Test programs for `App/Core` and `App/Sim` |

- `App/Core` and `App/Sim` import only Foundation and simd. The tests compile them into a Mac command line program and
  play full shifts with bots, without a phone or a simulator: [`Tests/HeadlessAI/main.swift`](Tests/HeadlessAI/main.swift).
- Network messages use a compact binary format, [`App/Core/Codec.swift`](App/Core/Codec.swift). Two phones with different
  message layouts notice it before they connect and ask for an update. A test fails if a regular snapshot of a crowded
  mall reaches 3,000 bytes.
- The patrol car uses a bicycle model with tire slip, so it can drift with the handbrake:
  [`App/Core/VehCarDrive.swift`](App/Core/VehCarDrive.swift).
- Bot guards use the same actions as the buttons a player presses:
  [`App/Sim/GuardBots.swift`](App/Sim/GuardBots.swift) and [`App/Sim/CombatBots.swift`](App/Sim/CombatBots.swift).
- Characters and animations load from two small binary formats, [`App/View/CharRC.swift`](App/View/CharRC.swift),
  described in [`docs/ASSET_FORMAT.md`](docs/ASSET_FORMAT.md).

## Run it

You need a Mac with Xcode. The project was made with Xcode 26, and the game runs on iOS 17 or later.

1. Open `RentACop.xcodeproj`.
2. Pick an iPhone simulator and press Run, then tap PLAY SOLO.
3. To use real phones, open Signing & Capabilities, turn on automatic signing, choose your team and change the bundle id
   `com.example.rentacop`. One phone taps HOST SHIFT, the others tap JOIN SHIFT.

The tests run in Terminal on the Mac:

```bash
bash tools/headless.sh Tests/HeadlessSmoke mall   # map, paths and movement (also: supermarket, airport)
bash tools/headless.sh Tests/HeadlessCombat       # fights, falls and vehicles
bash tools/headless.sh Tests/HeadlessAI quick     # bots play shifts and every kind of callout
bash tools/headless.sh Tests/HeadlessNet          # network messages, also with broken data
bash tools/headless.sh Tests/HeadlessCar          # patrol car
bash tools/headless.sh Tests/HeadlessAirport      # airport paths
bash tools/headless.sh Tests/HeadlessAudio        # sound files
```

### Assets that are not included

The detailed character models, the motion capture clips, the patrol car and weapon models and some sounds are not in
this repo, because their licenses do not allow sharing them or are unclear. The game runs without them: it builds people,
the car and the weapons from code, like the shopper in the supermarket picture, and plays a similar sound or no sound. The
shoplifter in the first picture is one of the missing models. The full list is in [CREDITS.md](CREDITS.md).

## Built with

Swift 5, SceneKit, SwiftUI, MultipeerConnectivity, AVAudioEngine and simd. No third-party packages.

## Status

Playable prototype, December 2026.
