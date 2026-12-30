# Asset formats

The game loads its characters, props and animations from two small binary formats:

* `.rcmesh`: one skinned character or one static prop, with up to 3 levels of detail (LODs)
* `.rcclip`: one animation at 30 frames per second

The reader is [`App/View/CharRC.swift`](../App/View/CharRC.swift). It checks bounds on every read and returns nil for a
bad file, and the game then uses its built-in version of that character, prop or motion.

## Add your own files

None of these files are in the repo (see [CREDITS.md](../CREDITS.md)). To add some, put them here:

| Folder | Files |
|---|---|
| `App/Resources/Characters` | `<model>.rcmesh` and its JPEG textures |
| `App/Resources/Clips` | `clip_<id>.rcclip` and `clips.json` |
| `App/Resources/Props` | `prop_<id>.rcmesh`, its JPEG textures and `props.json` |

Xcode picks up every file in the `App` folder by itself. The model names the game looks for are in `CharModelName`
([`App/View/CharModel.swift`](../App/View/CharModel.swift)), for example `chr_terry` for the guard TINY TERRY. The
skinned characters are used only when `clip_idle.rcclip` is present. The clip ids are in
[`App/View/CharClipMap.swift`](../App/View/CharClipMap.swift) and `LocoSet`
([`App/View/CharClips.swift`](../App/View/CharClips.swift)).

## Conventions

* All numbers are little-endian. A string is one length byte followed by UTF-8 bytes.
* Y is up, units are meters, the character faces -Z and its left hand is at -X.
* The origin is the floor point under the hips.
* Triangles are counter-clockwise seen from outside.
* Quaternions are stored as x, y, z, w. Matrices are 16 floats, column by column.
* The UV origin is the top left of the image.

## The shared skeleton

All characters use the same 52 bones in the same order, and every bone has the same rest rotation in every model. Only
the bone positions differ. Because of that, one clip plays on every character without retargeting at run time.

| Index | Bone | Parent | | Index | Bone | Parent |
|---|---|---|---|---|---|---|
| 0 | Hips | none | | 26 | RightArm | RightShoulder |
| 1 | Spine | Hips | | 27 | RightForeArm | RightArm |
| 2 | Spine1 | Spine | | 28 | RightHand | RightForeArm |
| 3 | Spine2 | Spine1 | | 29 to 31 | RightHandThumb1 to 3 | RightHand, then the bone before |
| 4 | Neck | Spine2 | | 32 to 34 | RightHandIndex1 to 3 | same |
| 5 | Head | Neck | | 35 to 37 | RightHandMiddle1 to 3 | same |
| 6 | LeftShoulder | Spine2 | | 38 to 40 | RightHandRing1 to 3 | same |
| 7 | LeftArm | LeftShoulder | | 41 to 43 | RightHandPinky1 to 3 | same |
| 8 | LeftForeArm | LeftArm | | 44 | LeftUpLeg | Hips |
| 9 | LeftHand | LeftForeArm | | 45 | LeftLeg | LeftUpLeg |
| 10 to 12 | LeftHandThumb1 to 3 | LeftHand, then the bone before | | 46 | LeftFoot | LeftLeg |
| 13 to 15 | LeftHandIndex1 to 3 | same | | 47 | LeftToeBase | LeftFoot |
| 16 to 18 | LeftHandMiddle1 to 3 | same | | 48 | RightUpLeg | Hips |
| 19 to 21 | LeftHandRing1 to 3 | same | | 49 | RightLeg | RightUpLeg |
| 22 to 24 | LeftHandPinky1 to 3 | same | | 50 | RightFoot | RightLeg |
| 25 | RightShoulder | Spine2 | | 51 | RightToeBase | RightFoot |

A lite model (shoppers) has the 22 bones without fingers: 0 to 9, 25 to 28 and 44 to 51.

## .rcmesh

### Header (64 bytes)

| Offset | Type | Field |
|---|---|---|
| 0 | char[4] | magic `RCM1` |
| 4 | u16 | version, 1 |
| 6 | u16 | flags: value 2 = lite skeleton |
| 8 | u8 | kind: 0 guard, 1 shopper, 2 monster, 3 other |
| 9 | u8 | number of LODs |
| 10 | u8 | number of textures |
| 11 | u8 | number of materials |
| 12 | u16 | number of bones (0 for a prop) |
| 14 | u16 | reserved |
| 16 | f32 | height in meters |
| 20 | f32 | height of the Hips joint above the floor |
| 24 | f32 x3 | bounding box min |
| 36 | f32 x3 | bounding box max |
| 48 | u32 | offset of the bone table |
| 52 | u32 | offset of the texture table |
| 56 | u32 | offset of the LOD table |
| 60 | u32 | size of the whole file (the reader rejects a file with another size) |

### Bone table, one record per bone, parents first

| Type | Field |
|---|---|
| string | name |
| i16 | parent, as an index in this table (-1 for Hips) |
| u8 | index in the shared skeleton |
| u8 | reserved |
| f32 x3 | rest position relative to the parent |
| f32 x4 | rest rotation relative to the parent |
| f32 x16 | inverse bind matrix |

### Texture table, one record per texture

| Type | Field |
|---|---|
| u8 | role: 0 base color, 1 normal map, 2 roughness |
| u8 | LOD it belongs to (255 = all) |
| string | file name (JPEG) |

### LOD table, one record per LOD, the most detailed first

| Type | Field |
|---|---|
| u32 | number of vertices |
| u32 | number of indices (triangles x 3) |
| u8 | bytes per index: 2 or 4 |
| u8 | number of submeshes |
| u16 | reserved |
| u32 x6 | offsets of positions, normals, UVs, joints, weights, indices |
| per submesh | u8 material, u8 x3 reserved, u32 first index, u32 number of indices |

The streams are tightly packed, so they go straight into an `SCNGeometrySource`:

| Stream | Type per vertex |
|---|---|
| positions | f32 x3 |
| normals | f32 x3 |
| UVs | f32 x2 |
| joints | u8 x4, indices in this file's bone table |
| weights | u8 x4, sum 255 |
| indices | u16 or u32, triangle list |

Material 0 is the body, material 1 is the head and hair. In first person the game hides material 1 of your own body, so
the camera never sees the inside of the head.

A prop has no bones, and its joint and weight offsets are 0.

## .rcclip

### Header (48 bytes)

| Offset | Type | Field |
|---|---|---|
| 0 | char[4] | magic `RCC1` |
| 4 | u16 | version, 1 |
| 6 | u16 | flags: 1 = loop, 2 = stays in place, 4 = has a root track |
| 8 | u16 | frames per second, 30 |
| 10 | u16 | number of frames |
| 12 | u16 | number of bones, 52 |
| 14 | u16 | number of events |
| 16 | f32 | length in seconds |
| 20 | f32 | walking or running speed in hip heights per second, 0 for other clips |
| 24 | f32 | hip height of the source recording (information only) |
| 28 | u32 | offset of the bone names |
| 32 | u32 | offset of the rotations |
| 36 | u32 | offset of the hips track |
| 40 | u32 | offset of the root track, 0 = none |
| 44 | u32 | offset of the events |

### Data

* Rotations: frames x 52 quaternions, frame by frame. Each one is 4 signed 16-bit numbers (value / 32767). It is the
  local rotation of the bone.
* Hips: one f32 x3 per frame, the distance of the hips from their rest position, in hip heights. The game multiplies it
  by the hip height of the model, so tall and short characters both keep their feet on the floor.
* Root: one f32 x4 per frame (x, 0, z, yaw), the travel that was taken out of the hips.
* Events: a u16 frame and a name, sorted by frame. The game uses `impact` for the moment a hit lands, and `step_l` and
  `step_r` for footsteps.

## clips.json

One object per clip id. The game uses the list of ids to load all clips in the background, and `pair` to place two people
who share a move:

```json
{
  "back_bottom": {
    "pair": { "partner": "back_top", "partnerOffset": [0, -0.19, 0.2], "partnerYawDeg": 0, "applyRoot": false }
  }
}
```

`partnerOffset` is in meters, in the space of the character that plays this clip. With `applyRoot` the root tracks of
both clips are added.

## props.json

One object per prop id with its named points in meters. The game reads the points of the patrol car that place the first
person camera and the hands on the wheel. Without them it uses the numbers in
[`App/Core/MallCar.swift`](../App/Core/MallCar.swift).

```json
{
  "prop_patrol_car": {
    "seats": {
      "driver": [-0.38, 0.8, 0.163], "passenger": [0.38, 0.8, 0.163],
      "rearLeft": [-0.42, 0.82, 1.063], "rearRight": [0.42, 0.82, 1.063]
    },
    "steeringWheel": [-0.38, 1.0, -0.177]
  }
}
```
