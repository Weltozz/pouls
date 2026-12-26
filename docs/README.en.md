# Pouls

Pouls puts CPU usage and battery status in the macOS menu bar. Click the graph for per-core activity, load averages and uptime. Click the battery for charging time, capacity, temperature and cycle count when available.

[Français](../README.md) · [Contributing](../CONTRIBUTING.md)

<p align="center">
  <img src="pouls.png" width="624" alt="Two Pouls menus showing CPU usage by core and estimated time to a full charge.">
</p>

*The interface is in French. This preview uses synthetic data rendered by the app’s own views.*

## Build and run

Use macOS 14 or later with an Apple toolchain providing Swift 6. Run `swift --version` to check. If the developer tools are missing, run `xcode-select --install`.

```sh
git clone https://github.com/Weltozz/pouls.git
cd pouls
make app
open build/Pouls.app
```

Look in the menu bar. Pouls has no Dock icon. The build uses ad hoc signing and the macOS App Sandbox. No personal signing identity or third-party package is required.

To install, choose **Quitter Pouls** first. The following commands replace any previous copy in `~/Applications/Pouls.app` and open the installed version.

```sh
make installer
open "$HOME/Applications/Pouls.app"
```

- **Lancer à l’ouverture de session** starts Pouls at login.
- **Intervalle de mesure** sets the CPU sampling interval to 1, 2, 5 or 10 seconds. The default is 2 seconds.
- **Affichage du processeur** switches between text, a gauge and a graph. Select **Pourcentage à côté** to add the number.
- **Apparence de la batterie** controls the text, symbol and color for each power state.
- **Éléments de la barre** lets you hide an indicator. On desktop Macs only the CPU indicator appears.

Battery estimates depend on macOS and the hardware. Calculated capacity may differ from System Settings. CPU activity is averaged across all cores.

To uninstall, disable login launch, quit Pouls and move the installed app to the Trash.

## Local data and tests

The app reads local system counters, stores settings on the Mac and sends no telemetry. Sampling pauses while the display sleeps or the session is locked. Review diagnostics for personal information before sharing them.

Run `make test` on macOS. The rendering tests draw offscreen and write previews to `build/instantanes/`. Run `swift test --filter PreviewTests` to generate the image above.

## License

[MIT License](../LICENSE) © 2026 Weltozz.
