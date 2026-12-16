# CH93 for X-Plane 12

The Mid-Continent CH93 "Chronos" digital clock, rebuilt for X-Plane 12.

Six LED digits, three buttons and all seven part numbers. It runs on X-Plane's own clock and the aircraft's electrical bus.

<p align="center"><img src="docs/gallery/ch93.png" width="480" alt="The CH93 6420093-2 showing local time 11:45:15"></p>

## A quick look

<table>
<tr>
<td width="50%"><img src="docs/gallery/cockpit.png" alt="The CH93 in the panel of a Cessna 172 in X-Plane 12"><br>
<sub>A 2¼-inch hole is all it needs. Shown here mounted from behind, in a C172 panel.</sub></td>
<td width="50%"><img src="docs/gallery/type1_type2.png" alt="A Type 1 unit and a Type 2 unit side by side"><br>
<sub>Type 1 is a clock and flight timer. Type 2 adds a voltmeter and an outside air temperature display.</sub></td>
</tr>
<tr>
<td><img src="docs/gallery/type2_modes.png" alt="The six modes of a Type 2 unit: local time, UTC, flight timer, timer, volts and OAT"><br>
<sub>Local time, UTC, FLIGHT, TIMER, VOLTS and OAT. One MODE button steps through them, as on the real unit.</sub></td>
<td><img src="docs/gallery/day_night.png" alt="The display at noon, at 17:40 and at 22:00"><br>
<sub>Bright in the sun and dim at night. The display follows the light in the cockpit by itself.</sub></td>
</tr>
<tr>
<td colspan="2"><img src="docs/gallery/part_numbers.png" alt="The USB ports of part numbers 6420093-0 to -6"><br>
<sub>6420093-0 to -6: no USB, USB-A, USB-C, or both. One line in the settings file chooses the part number.</sub></td>
</tr>
</table>

## Read the manual

Everything lives in **[CH93_Manual.pdf](CH93_Manual.pdf)**: the modes and buttons, setting the time, both timers, installing it, every setting, command and dataref, and where it differs from the real unit.

This README stays short on purpose. One place to update, one place to look.

## What you get

- Local time and UTC, set the way the real unit is set, running on X-Plane's clock
- A flight timer that starts with the engine, at lift-off or with power (you choose), and a total that cannot be reset
- An elapsed timer and a countdown timer that keep running while you look at the other modes
- On Type 2 units, the bus voltage and the outside air temperature, in °C or °F
- The real unit's low-voltage shutdown, at 10 V, 12 V or 22 V depending on the part number
- All seven part numbers, 6420093-0 to -6, with their own front panels and USB ports
- A display that dims with the light around it, and lit button legends
- Settings and timers kept from one flight to the next
- 3D buttons that press in, and commands for your own bindings
- A pop-out window of the whole unit, with its live display and working buttons
- `Log.txt` lines that say what went wrong and who fixes it

## Quick start (aircraft authors)

1. Copy `scripts/custom_device_CH93/` to `<aircraft>/plugins/xlua/scripts/`. The zip on the
   [Releases](../../releases) page holds just this folder.
2. In Plane Maker, **Standard > Objects**, add two ordinary objects at the same position and rotation:
   `../plugins/xlua/scripts/custom_device_CH93/3D/CH93.obj` and
   `../plugins/xlua/scripts/custom_device_CH93/3D/CH93_screen.obj`.
   The origin is the centre of the round face, on the front of the panel.
   Tick **clickable** for `CH93.obj`; the click regions are then ready.
3. In `ch93_config.ini`, choose the part number (`variant`, the -2 as shipped) and the bus that
   powers it (`power_bus`). For a unit mounted from behind the panel, set `hide_screws = on`.
4. Go fly.

Every setting, the flight timer choices, hiding the instrument it replaces, and the `[CH93]` lines in
`Log.txt`: manual, *Installation and Settings*. Commands and datarefs: *Datarefs and Commands*.

**Pop-out window.** Bind a key to `laminar/ch93/popup_toggle` to open the whole unit in a window of
its own; see the manual, *Buttons and Modes*.

**Needs** X-Plane 12.4.4 or later, and XLua 2 in the aircraft's `plugins/xlua/` (not included;
get it from the [XLua repository](https://github.com/X-Plane/XLua)).
Tested on Windows only; macOS and Linux were checked by reading the code.

**Before you ship your aircraft**
- Make sure the folder has no `ch93_state.ini`. That is the pilot's memory, written at run time.
- Keep the `LICENSE` file in the folder.

**Ready to use.** Everything an aircraft needs is set in `ch93_config.ini`; you should not need to
touch the scripts or the art. The license still lets you. If something does not work, or you
need something it does not do, please open an [Issue](../../issues).

## Under the hood

- Drawn live with X-Plane's Panel Graphics through XLua 2: seven-segment digits with their own glow,
  and the unlit segments showing faintly, as on the real LED display.
- The modes, buttons, timers and power follow Mid-Continent's *CH93 Series Installation Manual and
  Operating Instructions* (9018205 Rev L). Where it says nothing, the manual's *Rules of Our Own*
  says what the unit does.
- Brightness follows X-Plane's ambient light in the cockpit, with no dimmer to set up.
- The 3D buttons ease down and spring back (`ch93_motion.lua`): a quick tap still shows a full press,
  and a held button stays down.

## Files

```
scripts/custom_device_CH93/
  custom_device_CH93.lua   master script: settings, datarefs, commands, the screen and the clock
  ch93_logic.lua           modes, buttons, timers and power
  ch93_draw.lua            the digits on the display
  ch93_motion.lua          3D button travel (eased)
  ch93_config.ini          the installation settings, documented line by line
  LICENSE                  the license
  3D/                      CH93.obj (unit and buttons), CH93_screen.obj (display) and textures
  popup/                   the pop-out window's face, one per part number
CH93_Manual.pdf            the manual
docs/gallery/              the pictures above
```

Version 1 (`Log.txt` shows `[CH93] OK version 1`).

## Credits

CH93 for X-Plane, by Tiezheng Eric Xu for Laminar Research.
Behaviour per Mid-Continent's manual listed above; the manual is not included.

Mid-Continent, Chronos and CH93 are trademarks of Mid-Continent Instruments and Avionics. The
Mid-Continent name and logo appear on the 3D unit only to depict the real product. This project is
not affiliated with or endorsed by Mid-Continent.

## License

X-Plane Add-on License 1.0; see [LICENSE](LICENSE). In short: free to use, change and include in
your own X-Plane add-ons, free or paid, for use in X-Plane only. Keep the copyright notice and the
license with it. It gives no right to use the Mid-Continent, Laminar Research or X-Plane names
or logos.
