# Credits

## Music

All music is by Kevin MacLeod ([incompetech.com](https://incompetech.com)), licensed under
[Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/). Each track was shortened, volume
matched and cross-faded into a loop for the game.

| File in `App/Resources/Music` | Track |
|---|---|
| `mus_menu.m4a` | Lobby Time |
| `mus_shift.m4a` | Local Forecast - Elevator |
| `mus_action.m4a` | Run Amok |
| `mus_blackFriday.m4a` | Movement Proposition |
| `mus_report.m4a` | Bossa Antigua |
| `mus_investigate.m4a` | Investigations |
| `mus_night.m4a` | Static Motion |
| `mus_lockup.m4a` | Darkest Child |
| `mus_monster.m4a` | Darkling |
| `mus_fired.m4a` | Comfortable Mystery 4 |

## Sound effects

Every file in `App/Resources/Sounds` was trimmed, mixed and volume matched from these CC0 recordings:

| Source | License |
|---|---|
| [BigSoundBank](https://bigsoundbank.com) by Joseph SARDIN | CC0 |
| [Impact Sounds](https://kenney.nl/assets/impact-sounds) and [Interface Sounds](https://kenney.nl/assets/interface-sounds) by Kenney | CC0 |
| [Punch](https://opengameart.org/content/punch) by qubodup | CC0 |
| [Sound Effects Pack](https://opengameart.org/content/sound-effects-pack) by Owlish Media | CC0 |
| [100 CC0 SFX](https://opengameart.org/content/100-cc0-sfx), [75 CC0 breaking / falling / hit SFX](https://opengameart.org/content/75-cc0-breaking-falling-hit-sfx) and [80 CC0 creature SFX](https://opengameart.org/content/80-cc0-creature-sfx) by rubberduck | CC0 |
| [Swishes Sound Pack](https://opengameart.org/content/swishes-sound-pack) by artisticdude | CC0 |
| [Male grunt/yelling sounds](https://opengameart.org/content/male-gruntyelling-sounds) by haeldb | CC0 |
| [Female High Pitched Scream SFX](https://opengameart.org/content/female-high-pitched-scream-sfx) by wuxiascrub | CC0 |
| [Electricity Sound Effects](https://opengameart.org/content/electricity-sound-effects-0) by BMacZero | CC0 |
| [Big Scary Troll Sounds](https://opengameart.org/content/big-scary-troll-sounds) by Darsycho | CC0 |
| [CC0 Deep Monster Roar](https://opengameart.org/content/cc0-deep-monster-roar) by trazzz123 | CC0 |
| [Cry of woman](https://commons.wikimedia.org/wiki/File:Cry_of_woman.ogg) by AlucardsBride | CC0 |

`sfx_loopSiren`, `sfx_sirenChirp`, `sfx_loopFountain`, `sfx_loopScooter` and `sfx_loopCart` are synthesized for this game.

## Textures

`App/Resources/Textures` comes from [ambientCG](https://ambientcg.com) (CC0), resized to 512 px (the main floor to
1024 px).

| Texture | ambientCG asset | Texture | ambientCG asset |
|---|---|---|---|
| terrazzo | Terrazzo001 | concrete | Concrete034 |
| tilewhite | Tiles107 | sidewalk | Concrete031 |
| marble | Marble006 | asphalt | Asphalt031 |
| woodfloor | WoodFloor041 | plaster | Plaster001 |
| wood | Wood066 | brick | Bricks059 |
| carpet | Carpet016 | metal | Metal032 |
| fabric | Fabric030 | | |

## Not included

The licenses of these assets do not allow sharing the files in a public repo, or are not clear about it. The game runs
without them.

| Asset | What the game does without it |
|---|---|
| Character models (`App/Resources/Characters/*.rcmesh` + textures) | Builds people from code (`App/View/CharParts.swift`) |
| Motion capture clips (`App/Resources/Clips/*.rcclip`) | Uses the code-driven poses of the same bodies |
| Patrol car, wheel, pistol and taser models (`App/Resources/Props/*.rcmesh`) | Uses the car and weapons built from code |
| Some sound effects (listed in `Tests/HeadlessAudio/main.swift`) | Plays a similar sound, or stays silent |
| Room tone for the mall and the parking lot (`amb_*.m4a`) | Stays silent |

To add your own files, see [docs/ASSET_FORMAT.md](docs/ASSET_FORMAT.md).
