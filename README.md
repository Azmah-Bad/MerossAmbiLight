# MerossAmbiLight

Makes a Meross smart bulb follow your Mac's screen: the bulb takes the dominant color, dims with the picture and turns off when the screen is nearly black. Commands go straight to the bulb over the local network.

Tested with a Meross MSL120 bulb on an Apple silicon Mac.

## Requirements

- macOS 14 or later
- Xcode command line tools (`xcode-select --install`)
- Python 3.9 or later, for `meross-light`
- A Meross color bulb already set up in the Meross app, on the same network as the Mac

## Install

```bash
mkdir -p ~/.local/bin
swiftc -O *.swift -o ~/.local/bin/meross-screen-sync
install -m 755 meross-light ~/.local/bin/meross-light
```

Make sure `~/.local/bin` is in your `PATH`.

## Set up

```bash
meross-light login
```

This asks for the bulb's hostname or IP address, shown in the Meross app or your router, and for your Meross account. The bulb only accepts commands signed with a key tied to that account. The password is hashed and sent to Meross once to fetch the key. The hostname and key are saved in `~/.config/meross-light.json`, readable only by you. Keep that file private.

## Follow the screen

```bash
meross-screen-sync
```

Press Ctrl-C to stop; the bulb goes back to its previous state. On first use, macOS asks you to allow Screen Recording for your terminal app. Screen images are processed in memory and never saved or sent anywhere.

| Option | Meaning |
|---|---|
| `--interval 0.5` | Minimum seconds between updates (default 0.1) |
| `--max-brightness 50` | Bulb brightness for a fully bright screen (default 100) |
| `--display 2` | Follow another display (1 is the main one) |
| `--host 192.168.1.20` | Use another bulb than the one saved at login |

**Flashing lights:** fast-cutting video can make the bulb change several times a second. Use a longer `--interval` if anyone nearby is sensitive to flashing.

Color settings, such as `saturationBoost` and `darkScreenBrightness`, are at the top of `ScreenColor.swift`. Rebuild after changing them.

## Control the bulb by hand

```bash
meross-light on
meross-light off
meross-light status
meross-light brightness 40
meross-light temperature 20
meross-light color ff8800
```

`temperature` goes from 1 (warm) to 100 (cool).

## Credits

The Meross protocol details come from [MerossIot](https://github.com/albertogeniola/MerossIot). This project is not affiliated with Meross.
