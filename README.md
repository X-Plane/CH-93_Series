# CH93 for X-Plane 12

The Mid-Continent CH93 "Chronos" digital clock, rebuilt for X-Plane 12: six LED digits, three working buttons and all seven part numbers.

<img src="docs/gallery/hero.jpg" alt="The CH93 in the panel of a Cessna 172 in X-Plane 12">

**[Download](../../releases/latest)** · **[Manual (PDF)](CH93_Manual.pdf)** · **[Quick start](#quick-start-aircraft-authors)**

<sub>Every picture on this page was taken in X-Plane 12. In the day and night pictures, everything but the clock is blurred.</sub>

## Day and night

<table>
<tr>
<td width="50%"><img src="docs/gallery/light_day.jpg" alt="The CH93 in the cockpit by day"></td>
<td width="50%"><img src="docs/gallery/light_night.jpg" alt="The CH93 in the cockpit at night"></td>
</tr>
</table>

The display follows the light in the cockpit by itself. There is no dimmer to set up.

## Seven part numbers

One line in the settings file chooses the unit.

<table>
<tr>
<td width="25%"><img src="docs/gallery/pn_0.jpg" alt="6420093-0"><br><b>-0</b> · Type 2<br><sub>No USB</sub></td>
<td width="25%"><img src="docs/gallery/pn_1.jpg" alt="6420093-1"><br><b>-1</b> · Type 1<br><sub>Two USB-A, 2.1 A</sub></td>
<td width="25%"><img src="docs/gallery/pn_2.jpg" alt="6420093-2"><br><b>-2</b> · Type 1<br><sub>Two USB-A, 3.0 A</sub></td>
<td width="25%"><img src="docs/gallery/pn_3.jpg" alt="6420093-3"><br><b>-3</b> · Type 2<br><sub>One USB-A</sub></td>
</tr>
<tr>
<td><img src="docs/gallery/pn_4.jpg" alt="6420093-4"><br><b>-4</b> · Type 2<br><sub>Two USB-A</sub></td>
<td><img src="docs/gallery/pn_5.jpg" alt="6420093-5"><br><b>-5</b> · Type 2<br><sub>USB-C and USB-A</sub></td>
<td><img src="docs/gallery/pn_6.jpg" alt="6420093-6"><br><b>-6</b> · Type 2<br><sub>Two USB-C</sub></td>
<td><img src="docs/gallery/front_plate.jpg" alt="The unit with its square front plate"><br><b>Front plate</b><br><sub>On every unit as shipped; <code>hide_screws = on</code> removes it</sub></td>
</tr>
</table>

Type 1 is a clock and flight timer. Type 2 adds the bus voltage and the outside air temperature.
The -5 is for 28 V aircraft: it goes dark below 22 V. The -6 needs 12 V, the others 10 V.

## Six modes, one button

<table>
<tr>
<td width="33%"><img src="docs/gallery/mode_local.jpg" alt="Local time"><br><b>Local time</b></td>
<td width="33%"><img src="docs/gallery/mode_utc.jpg" alt="UTC"><br><b>UTC</b></td>
<td width="33%"><img src="docs/gallery/mode_flight.jpg" alt="Flight timer"><br><b>FLIGHT</b> · hours flown</td>
</tr>
<tr>
<td><img src="docs/gallery/mode_timer.jpg" alt="Timer"><br><b>TIMER</b> · up or down</td>
<td><img src="docs/gallery/mode_volts.jpg" alt="Volts"><br><b>VOLTS</b> · Type 2</td>
<td><img src="docs/gallery/mode_oat.jpg" alt="Outside air temperature"><br><b>OAT</b> · Type 2, °C or °F</td>
</tr>
</table>

It runs on X-Plane's own clock, and keeps its settings and timers from one flight to the next.

## A window of its own

<img src="docs/gallery/popout.jpg" alt="The pop-out window over the X-Plane cockpit">

Bind a key to `laminar/ch93/popup_toggle` to open the whole unit in a window, with its live display and working buttons.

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
