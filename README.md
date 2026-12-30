

# Stop Sticks

Throwable police stop sticks for FiveM. Grab them from an emergency vehicle's trunk, throw them across the road, and reel them in with the pull cord. Tires that roll over them burst.

Preview : https://github.com/user-attachments/assets/2ce84b1e-ca12-46f0-a75e-9927a2ef8de3


## Requirements

- OneSync
- [ox_target](https://github.com/overextended/ox_target)

## Install

1. Drop `stopsticks` in your resources and add `ensure stopsticks` after `ox_target`.
2. Give police access: `add_ace group.police stopsticks.use allow`

Settings are in `config.lua`.

## Integration (optional)

Works standalone. To use your own framework, inventory or notifications, edit the short functions in `server/integration.lua`:

| Function | Purpose |
|---|---|
| `canUse(src)` | Who can use stop sticks (job or duty check) |
| `notify(src, msg)` | Show a message |
| `hasItem(src)` | Does the player have the item |
| `giveItem(src)` / `takeItem(src)` | Give or take one item, return `true` if it worked |

### Making the sticks an item

1. Fill in `hasItem`, `giveItem` and `takeItem`, and set `inventory = true` in `config.lua`.
2. Add a `stopsticks` item to your inventory.
3. Make using the item call one of these:
   - Server: `exports.stopsticks:useItem(src)`
   - Client: `exports.stopsticks:useItem()`

Using the item takes the sticks in hand, using it again puts them away. Grabbing or picking them up gives the item, throwing or storing them takes it.

Example item for ox_inventory:

```lua
['stopsticks'] = {
    label = 'Stop Sticks',
    weight = 3000,
    stack = false,
    client = { export = 'stopsticks.useItem' },
},
```

If your inventory or anticheat removes unknown weapons, allow `WEAPON_STOPREEL` (the reel in your hand). For ox_inventory, put this in `server.cfg` before it starts: `setr inventory:ignoreweapons ["WEAPON_STOPREEL"]`

## Controls

| Key | Action |
|---|---|
| Third eye on an open emergency vehicle trunk | Grab / store |
| Hold right mouse, then left mouse | Aim and throw |
| Mouse wheel | Reel in |
| G | Drop the cord |
| Third eye on the stick or reel | Pick it up |

## License

Copyright (C) 2026 saber2k. [GNU GPL v3](LICENSE).
